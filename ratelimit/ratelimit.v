module ratelimit

// Deterministic, clock-agnostic token-bucket rate limiter. Callers pass a
// logical `now_ms`; nothing here reads a clock. Balances are exact integers
// in scaled units (1 whole token == window_ms units), so a refill of
// `rate_tokens` units per millisecond never rounds and never uses floats.
pub const default_max_keys = 256
pub const max_keys_limit = 4096
pub const max_key_bytes = 128
pub const max_capacity = 1000000
pub const max_window_ms = u64(86400000)

const err_uninit = 'ratelimit: limiter is not initialized, use new()'
const err_config = 'ratelimit: invalid config'
const err_key = 'ratelimit: invalid key'
const err_cost = 'ratelimit: cost or token count out of range'
const err_time = 'ratelimit: now_ms is earlier than the last observed time'
const err_full = 'ratelimit: all key slots hold active throttled keys'
const err_unknown = 'ratelimit: unknown key'

// Config describes `rate_tokens` tokens refilled per `window_ms`, with a burst
// ceiling of `capacity`. All four bounds are validated by new().
pub struct Config {
pub:
	capacity    int
	rate_tokens int
	window_ms   u64
	max_keys    int = default_max_keys
}

// Decision is the outcome of one allow() or peek() call.
pub struct Decision {
pub:
	allowed bool
	// whole tokens left after the decision, in 0..capacity
	remaining int
	// 0 when allowed, else the exact wait until `cost` tokens are affordable
	retry_after_ms u64
	// exact wait until the bucket is back at full capacity
	reset_after_ms u64
	cost           int
}

struct Bucket {
	key     string @[skip]
	scaled  u64    @[skip]
	last_ms u64    @[skip]
}

struct Plan {
	decision Decision @[skip]
	idx      int      @[skip]
	post     u64      @[skip]
	store    bool     @[skip]
}

// Limiter holds per-key buckets. The zero value and any JSON-decoded value
// are uninitialized and fail closed on every fallible method.
pub struct Limiter {
mut:
	initialized bool     @[skip]
	cfg         Config   @[skip]
	buckets     []Bucket @[skip]
	last_now    u64      @[skip]
}

fn (c Config) max_scaled() u64 {
	return u64(c.capacity) * c.window_ms
}

fn ceil_div(a u64, b u64) u64 {
	return a / b + if a % b == 0 { u64(0) } else { u64(1) }
}

// refill computes the balance at `now`. The early clamp keeps `delta * rate`
// within max_scaled, so even a delta of max_u64 cannot overflow.
fn (c Config) refill(scaled u64, last u64, now u64) u64 {
	max := c.max_scaled()
	if scaled >= max {
		return max
	}
	rate := u64(c.rate_tokens)
	delta := if now > last { now - last } else { u64(0) }
	if delta >= (max - scaled) / rate + 1 {
		return max
	}
	return scaled + delta * rate
}

// new validates `cfg` and returns a ready limiter.
pub fn new(cfg Config) !Limiter {
	if cfg.capacity < 1 || cfg.capacity > max_capacity || cfg.rate_tokens < 1
		|| cfg.rate_tokens > max_capacity || cfg.window_ms < 1 || cfg.window_ms > max_window_ms
		|| cfg.max_keys < 1 || cfg.max_keys > max_keys_limit {
		return error(err_config)
	}
	return Limiter{
		initialized: true
		cfg:         cfg
	}
}

// valid_key accepts 1..max_key_bytes of strict RFC 3629 UTF-8 and rejects
// C0 and C1 controls, bidi controls, and every Unicode White_Space code point,
// so a key cannot break a line of log output or carry bidi controls.
fn valid_key(s string) bool {
	if s == '' || s.len > max_key_bytes {
		return false
	}
	mut i := 0
	for i < s.len {
		b := int(s[i])
		mut cp := b
		mut n := 0
		if b < 0x80 {
			cp = b
		} else if b >= 0xC2 && b <= 0xDF {
			n = 1
			cp = b & 0x1F
		} else if b >= 0xE0 && b <= 0xEF {
			n = 2
			cp = b & 0x0F
		} else if b >= 0xF0 && b <= 0xF4 {
			n = 3
			cp = b & 0x07
		} else {
			return false
		}
		if n >= s.len - i {
			return false
		}
		for k in 1 .. n + 1 {
			c := int(s[i + k])
			if c & 0xC0 != 0x80 {
				return false
			}
			cp = cp * 64 + (c & 0x3F)
		}
		if (n == 2 && cp < 0x800) || (n == 3 && cp < 0x10000) || cp > 0x10FFFF
			|| (cp >= 0xD800 && cp <= 0xDFFF) || forbidden(cp) {
			return false
		}
		i += n + 1
	}
	return true
}

fn forbidden(cp int) bool {
	return cp <= 0x20 || (cp >= 0x7F && cp <= 0xA0) || cp == 0x61C || cp == 0x1680
		|| (cp >= 0x2000 && cp <= 0x200A) || cp == 0x200E || cp == 0x200F
		|| (cp >= 0x2028 && cp <= 0x202F) || cp == 0x205F || (cp >= 0x2066 && cp <= 0x2069)
		|| cp == 0x3000
}

fn (l &Limiter) find(key string) int {
	for i, b in l.buckets {
		if b.key == key {
			return i
		}
	}
	return -1
}

fn (l &Limiter) has_full(now u64) bool {
	max := l.cfg.max_scaled()
	for b in l.buckets {
		if l.cfg.refill(b.scaled, b.last_ms, now) == max {
			return true
		}
	}
	return false
}

// plan evaluates a request without touching `l`, so peek() and allow() agree.
fn (l &Limiter) plan(key string, cost int, now u64) !Plan {
	if !l.initialized {
		return error(err_uninit)
	}
	if !valid_key(key) {
		return error(err_key)
	}
	if cost < 0 || cost > l.cfg.capacity {
		return error(err_cost)
	}
	if now < l.last_now {
		return error(err_time)
	}
	idx := l.find(key)
	max := l.cfg.max_scaled()
	mut scaled := max
	if idx >= 0 {
		b := l.buckets[idx]
		scaled = l.cfg.refill(b.scaled, b.last_ms, now)
	} else if cost > 0 && l.buckets.len >= l.cfg.max_keys && !l.has_full(now) {
		// Refusing is what stops a flood of throwaway keys from evicting a
		// throttled key and thereby resetting its limit.
		return error(err_full)
	}
	rate := u64(l.cfg.rate_tokens)
	need := u64(cost) * l.cfg.window_ms
	allowed := scaled >= need
	post := if allowed { scaled - need } else { scaled }
	return Plan{
		decision: Decision{
			allowed:        allowed
			remaining:      int(post / l.cfg.window_ms)
			retry_after_ms: if allowed { u64(0) } else { ceil_div(need - scaled, rate) }
			reset_after_ms: ceil_div(max - post, rate)
			cost:           cost
		}
		idx:      idx
		post:     post
		store:    idx >= 0 || cost > 0
	}
}

// peek reports what allow() would return, without changing the limiter.
pub fn (l &Limiter) peek(key string, cost int, now_ms u64) !Decision {
	return l.plan(key, cost, now_ms)!.decision
}

// allow spends `cost` tokens from `key` when affordable. A refusal still
// advances the clock and keeps the accrued balance. cost == 0 only observes.
pub fn (mut l Limiter) allow(key string, cost int, now_ms u64) !Decision {
	p := l.plan(key, cost, now_ms)!
	l.last_now = now_ms
	if !p.store {
		return p.decision
	}
	entry := Bucket{
		key:     key
		scaled:  p.post
		last_ms: now_ms
	}
	if p.idx >= 0 {
		mut nb := l.buckets.clone()
		nb[p.idx] = entry
		l.buckets = nb
	} else {
		mut nb := if l.buckets.len >= l.cfg.max_keys {
			l.live_buckets(now_ms)
		} else {
			l.buckets.clone()
		}
		nb << entry
		l.buckets = nb
	}
	return p.decision
}

// live_buckets returns a fresh slice without buckets that are full at `now`.
fn (l &Limiter) live_buckets(now u64) []Bucket {
	max := l.cfg.max_scaled()
	mut out := []Bucket{cap: l.buckets.len + 1}
	for b in l.buckets {
		if l.cfg.refill(b.scaled, b.last_ms, now) != max {
			out << b
		}
	}
	return out
}

// refund returns up to `tokens` to an existing key and reports the new whole
// token balance, capped at capacity.
pub fn (mut l Limiter) refund(key string, tokens int, now_ms u64) !int {
	if !l.initialized {
		return error(err_uninit)
	}
	if !valid_key(key) {
		return error(err_key)
	}
	if tokens < 0 || tokens > l.cfg.capacity {
		return error(err_cost)
	}
	if now_ms < l.last_now {
		return error(err_time)
	}
	idx := l.find(key)
	if idx < 0 {
		return error(err_unknown)
	}
	b := l.buckets[idx]
	max := l.cfg.max_scaled()
	mut scaled := l.cfg.refill(b.scaled, b.last_ms, now_ms) + u64(tokens) * l.cfg.window_ms
	if scaled > max {
		scaled = max
	}
	mut nb := l.buckets.clone()
	nb[idx] = Bucket{
		key:     key
		scaled:  scaled
		last_ms: now_ms
	}
	l.buckets = nb
	l.last_now = now_ms
	return int(scaled / l.cfg.window_ms)
}

// reset_key forgets `key`; it reports whether the key existed. The clock is
// not advanced.
pub fn (mut l Limiter) reset_key(key string) !bool {
	if !l.initialized {
		return error(err_uninit)
	}
	if !valid_key(key) {
		return error(err_key)
	}
	idx := l.find(key)
	if idx < 0 {
		return false
	}
	mut nb := []Bucket{cap: l.buckets.len}
	for i, b in l.buckets {
		if i != idx {
			nb << b
		}
	}
	l.buckets = nb
	return true
}

// prune_full drops every bucket that is full at `now_ms`. A full bucket has the same available
// balance as an unseen key, though refund and reset_key distinguish tracked from dropped keys.
pub fn (mut l Limiter) prune_full(now_ms u64) !int {
	if !l.initialized {
		return error(err_uninit)
	}
	if now_ms < l.last_now {
		return error(err_time)
	}
	nb := l.live_buckets(now_ms)
	pruned := l.buckets.len - nb.len
	l.buckets = nb
	l.last_now = now_ms
	return pruned
}

// active_keys is the number of tracked buckets (0 for an uninitialized value).
pub fn (l &Limiter) active_keys() int {
	return l.buckets.len
}

// last_now_ms is the newest logical time observed (0 for an uninitialized value).
pub fn (l &Limiter) last_now_ms() u64 {
	return l.last_now
}
