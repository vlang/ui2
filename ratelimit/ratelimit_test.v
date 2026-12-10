module ratelimit

import x.json2

fn mk(capacity int, rate int, window u64, keys int) Limiter {
	return new(Config{
		capacity:    capacity
		rate_tokens: rate
		window_ms:   window
		max_keys:    keys
	}) or { panic('config rejected') }
}

fn fails_allow(mut l Limiter, key string, cost int, now u64) bool {
	l.allow(key, cost, now) or { return true }
	return false
}

fn test_config_validation() ! {
	good := Config{
		capacity:    1
		rate_tokens: 1
		window_ms:   1
	}
	assert good.max_keys == default_max_keys
	new(good) or { assert false }
	bad := [
		Config{
			capacity:    0
			rate_tokens: 1
			window_ms:   1
		},
		Config{
			capacity:    max_capacity + 1
			rate_tokens: 1
			window_ms:   1
		},
		Config{
			capacity:    1
			rate_tokens: 0
			window_ms:   1
		},
		Config{
			capacity:    1
			rate_tokens: max_capacity + 1
			window_ms:   1
		},
		Config{
			capacity:    1
			rate_tokens: 1
			window_ms:   0
		},
		Config{
			capacity:    1
			rate_tokens: 1
			window_ms:   max_window_ms + 1
		},
		Config{
			capacity:    1
			rate_tokens: 1
			window_ms:   1
			max_keys:    0
		},
		Config{
			capacity:    1
			rate_tokens: 1
			window_ms:   1
			max_keys:    max_keys_limit + 1
		},
		Config{},
	]
	for c in bad {
		new(c) or { continue }
		assert false
	}
	edge := new(Config{
		capacity:    max_capacity
		rate_tokens: max_capacity
		window_ms:   max_window_ms
		max_keys:    max_keys_limit
	})!
	assert edge.active_keys() == 0
}

fn test_fractional_refill_without_drift() ! {
	mut l := mk(1, 1, 3, 4)
	d0 := l.allow('k', 1, 0)!
	assert d0.allowed && d0.remaining == 0
	assert d0.reset_after_ms == 3
	d1 := l.allow('k', 1, 1)!
	assert !d1.allowed && d1.retry_after_ms == 2
	d2 := l.allow('k', 1, 2)!
	assert !d2.allowed && d2.retry_after_ms == 1
	d3 := l.allow('k', 1, 3)!
	assert d3.allowed
	// 1 token per 3 ms stays exact over a long run: 300 ms yields 100 tokens.
	mut granted := 0
	for t in u64(4) .. 304 {
		if l.allow('k', 1, t)!.allowed {
			granted++
		}
	}
	assert granted == 100
}

fn test_retry_after_boundary() ! {
	mut l := mk(10, 3, 1000, 4)
	d := l.allow('k', 10, 5)!
	assert d.allowed && d.remaining == 0
	assert d.reset_after_ms == 3334
	r := l.allow('k', 1, 5)!
	assert !r.allowed && r.retry_after_ms == 334 && r.remaining == 0 && r.cost == 1
	p := l.peek('k', 1, 5 + r.retry_after_ms - 1)!
	assert !p.allowed && p.retry_after_ms == 1
	ok := l.allow('k', 1, 5 + r.retry_after_ms)!
	assert ok.allowed && ok.retry_after_ms == 0
	assert ok.remaining == 0
	big := l.peek('k', 10, 5 + r.retry_after_ms)!
	assert !big.allowed && big.retry_after_ms == 3333
}

fn test_cost_zero_observes_only() ! {
	mut l := mk(5, 1, 10, 4)
	d := l.allow('new', 0, 7)!
	assert d.allowed && d.remaining == 5 && d.reset_after_ms == 0
	assert l.active_keys() == 0
	assert l.last_now_ms() == 7
	l.allow('k', 2, 8)!
	z := l.allow('k', 0, 8)!
	assert z.allowed && z.remaining == 3
	assert fails_allow(mut l, 'k', -1, 9)
	assert fails_allow(mut l, 'k', 6, 9)
	assert l.last_now_ms() == 8
}

fn test_max_u64_jump() ! {
	mut l := mk(1000000, 1000000, max_window_ms, 4)
	d := l.allow('k', 1000000, max_u64)!
	assert d.allowed && d.remaining == 0
	assert d.reset_after_ms == max_window_ms
	r := l.allow('k', 1, max_u64)!
	assert !r.allowed && r.retry_after_ms == 87
	assert l.last_now_ms() == max_u64
	mut m := mk(7, 3, 11, 4)
	m.allow('a', 7, 1)!
	jump := m.allow('a', 7, max_u64)!
	assert jump.allowed && jump.remaining == 0
	m2 := m.peek('a', 7, max_u64)!
	assert !m2.allowed && m2.retry_after_ms == 26
	mut s := mk(1, 1, 1, 1)
	s.allow('a', 1, 0)!
	full := s.allow('a', 1, max_u64)!
	assert full.allowed
}

fn test_active_key_flood_protection() ! {
	mut l := mk(2, 1, 1000, 3)
	l.allow('a', 2, 0)!
	l.allow('b', 1, 0)!
	l.allow('c', 1, 0)!
	assert l.active_keys() == 3
	for i in 0 .. 50 {
		assert fails_allow(mut l, 'dummy${i}', 1, 1)
	}
	assert l.active_keys() == 3
	assert l.last_now_ms() == 0
	// Existing throttled keys keep working and stay throttled.
	a := l.allow('a', 1, 1)!
	assert !a.allowed
	// b and c are full again at t=1001; a is not, so a dummy evicts only idle ones.
	n := l.allow('d', 1, 1001)!
	assert n.allowed && l.active_keys() == 2
	still := l.allow('a', 2, 1001)!
	assert !still.allowed && still.retry_after_ms == 999
	assert l.reset_key('d')!
	assert l.reset_key('a')!
	assert l.active_keys() == 0
}

fn test_refund() ! {
	mut l := mk(5, 1, 100, 4)
	if _ := l.refund('k', 1, 0) {
		assert false
	}
	l.allow('k', 5, 0)!
	assert l.refund('k', 2, 0)! == 2
	assert l.refund('k', 5, 0)! == 5
	assert l.refund('k', 0, 3)! == 5
	assert l.last_now_ms() == 3
	l.allow('k', 5, 3)!
	assert l.refund('k', 1, 103)! == 2
	for bad in [-1, 6] {
		if _ := l.refund('k', bad, 103) {
			assert false
		}
	}
	if _ := l.refund('k', 1, 102) {
		assert false
	}
	if _ := l.refund('other', 1, 103) {
		assert false
	}
	assert l.last_now_ms() == 103
}

fn test_peek_is_read_only() ! {
	mut l := mk(3, 1, 10, 2)
	l.allow('a', 3, 0)!
	snapshot := l
	assert l.peek('a', 1, 5)!.retry_after_ms == 5
	assert l.peek('fresh', 3, 5)!.allowed
	assert l.peek('fresh', 0, 5)!.remaining == 3
	assert l.last_now_ms() == 0 && l.active_keys() == 1
	assert snapshot.peek('a', 3, 30)!.allowed
	assert l.peek('a', 1, 0)!.retry_after_ms == 10
	assert l.peek('a', 1, 0)!.cost == 1
	l.allow('b', 1, 1)!
	if _ := l.peek('c', 1, 2) {
		assert false
	}
	if _ := l.peek('a', 4, 2) {
		assert false
	}
	l.allow('a', 0, 4)!
	if _ := l.peek('a', 1, 3) {
		assert false
	}
}

fn test_reset_key_and_prune_full() ! {
	mut l := mk(2, 1, 10, 5)
	l.allow('a', 1, 0)!
	l.allow('b', 2, 0)!
	assert !l.reset_key('zzz')!
	assert l.reset_key('a')!
	assert !l.reset_key('a')!
	assert l.active_keys() == 1
	l.allow('a', 1, 0)!
	assert l.prune_full(9)! == 0
	assert l.prune_full(10)! == 1
	assert l.active_keys() == 1
	assert l.last_now_ms() == 10
	assert l.prune_full(19)! == 0
	assert l.prune_full(19)! == 0
	assert l.active_keys() == 1
	if _ := l.prune_full(18) {
		assert false
	}
	assert l.prune_full(max_u64)! == 1
	assert l.active_keys() == 0
	if _ := l.reset_key('bad key') {
		assert false
	} else {
		assert err.msg() == err_key
	}
}

fn check_key_accepted(k string) ! {
	mut l := mk(1, 1, 1, 2)
	spent := l.allow(k, 1, 0)!
	assert spent.allowed
	again := l.peek(k, 1, 0)!
	assert !again.allowed
	assert l.refund(k, 1, 0)! == 1
	assert l.reset_key(k)!
}

// Each method gets its own call, so a key check missing from one of them is
// not hidden by the refusal of another.
fn check_key_refused(k string) {
	mut l := mk(1, 1, 1, 2)
	if _ := l.allow(k, 0, 0) {
		assert false
	} else {
		assert err.msg() == err_key
	}
	if _ := l.peek(k, 0, 0) {
		assert false
	} else {
		assert err.msg() == err_key
	}
	if _ := l.refund(k, 0, 0) {
		assert false
	} else {
		assert err.msg() == err_key
	}
	if _ := l.reset_key(k) {
		assert false
	} else {
		assert err.msg() == err_key
	}
}

fn test_key_validation() ! {
	check_key_accepted('api:tool_call.v2')!
	check_key_accepted('h\xC3\xA9llo')!
	check_key_accepted('\xE2\x82\xAC')!
	check_key_accepted('\xF0\x9F\x98\x80')!
	check_key_accepted('\xE2\x80\x8B')!
	check_key_accepted('\xF4\x8F\xBF\xBF')!
	check_key_accepted('a'.repeat(max_key_bytes))!
	check_key_refused('')
	check_key_refused('a'.repeat(max_key_bytes + 1))
	invalid := ['\xC0\x80', '\xC1\xBF', '\xE0\x80\x80', '\xE0\x9F\xBF', '\xF0\x80\x80\x80', '\xF0\x8F\xBF\xBF',
		'\xED\xA0\x80', '\xED\xBF\xBF', '\xF4\x90\x80\x80', '\xF5\x80\x80\x80', '\xFF', '\x80',
		'a\xBF', '\xE2\x82', '\xF0\x9F\x98', 'a\xC3', '\xC3', '\xC3(', '\xE2\x82(', '\xF0\x9F\x98(']
	for k in invalid {
		check_key_refused(k)
	}
	banned := ['a b', 'a\tb', 'a\nb', 'a\vb', 'a\fb', 'a\rb', 'a\x00b', 'a\x1Fb', 'a\x7Fb', 'a\xC2\x80b',
		'a\xC2\x85b', 'a\xC2\x9Fb', 'a\xC2\xA0b', 'a\xE1\x9A\x80b', 'a\xE2\x80\xA8b', 'a\xE2\x80\xA9b',
		'a\xE2\x80\xAFb', 'a\xE2\x81\x9Fb', 'a\xE3\x80\x80b', 'a\xD8\x9Cb', 'a\xE2\x80\x8Eb', 'a\xE2\x80\x8Fb',
		'a\xE2\x81\xA6b', 'a\xE2\x81\xA9b']
	for k in banned {
		check_key_refused(k)
	}
	for lo in 0 .. 11 {
		check_key_refused([u8(0xE2), 0x80, u8(0x80 + lo)].bytestr())
	}
	for lo in 0 .. 5 {
		check_key_refused([u8(0xE2), 0x80, u8(0xAA + lo)].bytestr())
	}
	for b in 0 .. 256 {
		if b >= 0x21 && b <= 0x7E {
			check_key_accepted([u8(b)].bytestr())!
		} else {
			check_key_refused([u8(b)].bytestr())
		}
	}
	for b1 in 0xC0 .. 0xE0 {
		for b2 in 0 .. 256 {
			cp := ((b1 & 0x1F) << 6) | (b2 & 0x3F)
			if b1 >= 0xC2 && b2 & 0xC0 == 0x80 && cp > 0xA0 && cp != 0x61C {
				check_key_accepted([u8(b1), u8(b2)].bytestr())!
			} else {
				check_key_refused([u8(b1), u8(b2)].bytestr())
			}
		}
	}
	mut l := mk(1, 1, 1, 2)
	if _ := l.allow('secret\tvalue', 1, 0) {
		assert false
	} else {
		assert !err.msg().contains('secret')
	}
}

// A cost of 0 at time 0 passes every other check of allow() and peek() on a zero
// config, so only the missing initialization can refuse it.
fn check_uninitialized(l Limiter) {
	mut u := l
	if _ := u.allow('k', 0, 0) {
		assert false
	} else {
		assert err.msg() == err_uninit
	}
	if _ := u.peek('k', 0, 0) {
		assert false
	} else {
		assert err.msg() == err_uninit
	}
	if _ := u.refund('k', 0, 0) {
		assert false
	} else {
		assert err.msg() == err_uninit
	}
	if _ := u.reset_key('k') {
		assert false
	} else {
		assert err.msg() == err_uninit
	}
	if _ := u.prune_full(0) {
		assert false
	} else {
		assert err.msg() == err_uninit
	}
	assert u.active_keys() == 0
	assert u.last_now_ms() == 0
}

fn test_zero_value_fails_closed() ! {
	check_uninitialized(Limiter{})
	check_uninitialized(json2.decode[Limiter]('{}')!)
	check_uninitialized(json2.decode[Limiter]('{"initialized":true}')!)
	check_uninitialized(json2.decode[Limiter]('{"last_now":5}')!)
	check_uninitialized(json2.decode[Limiter]('{"buckets":[{"key":"k"}]}')!)
	check_uninitialized(json2.decode[Limiter]('{"initialized":true,"cfg":{"capacity":5,"rate_tokens":1,"window_ms":10,"max_keys":2},"last_now":5}')!)
	mut live := mk(2, 1, 10, 3)
	live.allow('k', 1, 7)!
	check_uninitialized(json2.decode[Limiter](json2.encode(live))!)
}

fn test_regressive_time_is_refused() ! {
	mut l := mk(3, 1, 10, 3)
	l.allow('a', 1, 100)!
	assert fails_allow(mut l, 'a', 1, 99)
	assert fails_allow(mut l, 'new', 1, 99)
	if _ := l.prune_full(99) {
		assert false
	}
	assert l.allow('a', 0, 100)!.remaining == 2
	assert l.last_now_ms() == 100
}

fn test_copy_on_write_isolation() ! {
	mut a := mk(3, 1, 10, 3)
	a.allow('x', 1, 0)!
	a.allow('y', 3, 0)!
	// existing-key allow
	mut b := a
	b.allow('x', 1, 1)!
	assert a.peek('x', 0, 1)!.remaining == 2 && b.peek('x', 0, 1)!.remaining == 1
	// new-key allow
	mut c := a
	c.allow('z', 1, 1)!
	assert a.active_keys() == 2 && c.active_keys() == 3
	// Two copies that each append a key: with three keys stored the list has spare
	// room, so without a clone both would write the same slot.
	mut s := mk(3, 1, 10, 8)
	for k in ['x', 'y', 'z'] {
		s.allow(k, 1, 0)!
	}
	mut p := s
	mut q := s
	p.allow('p', 1, 0)!
	q.allow('q', 1, 0)!
	p_kept := p.reset_key('p')!
	q_kept := q.reset_key('q')!
	assert p_kept && q_kept
	// full-table new-key allow with pruning
	mut full := mk(1, 1, 10, 2)
	full.allow('p', 1, 0)!
	full.allow('q', 1, 0)!
	mut full2 := full
	full2.allow('r', 1, 10)!
	assert full.active_keys() == 2 && full2.active_keys() == 1
	// refund
	mut d := a
	d.refund('y', 2, 1)!
	assert a.peek('y', 0, 1)!.remaining == 0 && d.peek('y', 0, 1)!.remaining >= 2
	// reset_key
	mut e := a
	assert e.reset_key('x')!
	assert a.active_keys() == 2 && e.active_keys() == 1
	assert a.peek('x', 0, 0)!.remaining == 2
	// prune_full
	mut g := full
	assert g.prune_full(10)! == 2
	assert full.active_keys() == 2 && g.active_keys() == 0
	assert a.last_now_ms() == 0 && g.last_now_ms() == 10
	// source mutation after copy does not leak into the copy
	snap := a
	a.allow('y', 1, 100)!
	assert snap.peek('y', 0, 0)!.remaining == 0 && snap.last_now_ms() == 0
}

// The calls of the example in README.md, then the same limiter used until it refuses.
fn test_readme_example() ! {
	mut l := new(Config{
		capacity:    5
		rate_tokens: 10
		window_ms:   1000
	})!
	d := l.allow('agent:search', 1, 0)!
	assert d.allowed && d.remaining == 4
	p := l.peek('agent:search', 5, 0)!
	assert !p.allowed && p.retry_after_ms == 100
	assert l.refund('agent:search', 1, 0)! == 5
	mut allowed := 0
	for i in 0 .. 8 {
		if l.allow('agent:search', 1, u64(i))!.allowed {
			allowed++
		}
	}
	assert allowed == 5
	denied := l.allow('agent:search', 1, 8)!
	assert !denied.allowed
	assert denied.retry_after_ms == 92
	assert l.allow('agent:search', 1, 8 + denied.retry_after_ms)!.allowed
}

fn allow_error(mut l Limiter, key string, cost int, now u64) string {
	l.allow(key, cost, now) or { return err.msg() }
	return ''
}

fn refund_error(mut l Limiter, key string, tokens int, now u64) string {
	l.refund(key, tokens, now) or { return err.msg() }
	return ''
}

// The wait in retry_after_ms is exact for the bucket, but a retry at that time
// can still fail when another key or the end of u64 gets in the way.
fn test_retry_conditions_and_full_bucket_eviction() ! {
	// Another key drops the waiting key once it is full and takes its only slot.
	mut slot := mk(1, 1, 10, 1)
	slot.allow('a', 1, 0)!
	waiting := slot.allow('a', 1, 0)!
	assert !waiting.allowed && waiting.retry_after_ms == 10
	taken := slot.allow('b', 1, 10)!
	assert taken.allowed && slot.active_keys() == 1
	no_slot := allow_error(mut slot, 'a', 1, 10)
	assert no_slot == err_full
	evicted := refund_error(mut slot, 'a', 0, 10)
	assert evicted == err_unknown
	evicted_existed := slot.reset_key('a')!
	assert !evicted_existed

	// The retry time does not fit in u64.
	mut last := mk(1, 1, 2, 1)
	t := max_u64 - 1
	last.allow('k', 1, t)!
	late := last.allow('k', 1, t)!
	assert !late.allowed && late.retry_after_ms == 2
	at_max := last.allow('k', 1, max_u64)!
	assert !at_max.allowed && at_max.retry_after_ms == 1
	wrapped := t + late.retry_after_ms
	assert wrapped == 0
	wrapped_error := allow_error(mut last, 'k', 1, wrapped)
	assert wrapped_error == err_time

	// Another key moves the time past the retry time.
	mut moved := mk(1, 1, 2, 2)
	moved.allow('k', 1, 0)!
	denied := moved.allow('k', 1, 0)!
	assert !denied.allowed && denied.retry_after_ms == 2
	moved.allow('other', 0, 3)!
	past_error := allow_error(mut moved, 'k', 1, denied.retry_after_ms)
	assert past_error == err_time
	after := moved.allow('k', 1, 3)!
	assert after.allowed

	// A full key answers refund and reset_key while it is tracked, not once dropped.
	mut l := mk(1, 1, 10, 2)
	spent := l.allow('a', 1, 0)!
	assert spent.allowed && spent.remaining == 0 && spent.retry_after_ms == 0
	assert spent.reset_after_ms == 10
	balance := l.refund('a', 0, 10)!
	assert balance == 1 && l.active_keys() == 1
	mut tracked := l
	tracked_existed := tracked.reset_key('a')!
	assert tracked_existed
	pruned := l.prune_full(10)!
	assert pruned == 1
	dropped := refund_error(mut l, 'a', 0, 10)
	assert dropped == err_unknown
	dropped_existed := l.reset_key('a')!
	assert !dropped_existed
	back := l.allow('a', 1, 10)!
	assert back.allowed && back.remaining == 0 && back.retry_after_ms == 0
}

// Reference model: refills one millisecond at a time, so it shares no
// arithmetic shortcuts with the closed-form implementation.
struct MKey {
	name string
mut:
	scaled u64
	last   u64
}

struct Model {
	capa   int
	rate   int
	window u64
	maxk   int
mut:
	keys []MKey
	now  u64
}

fn (m Model) max() u64 {
	return u64(m.capa) * m.window
}

fn (m Model) bal(k MKey, now u64) u64 {
	mut s := k.scaled
	mut t := k.last
	for t < now && s < m.max() {
		s += u64(m.rate)
		t++
	}
	return if s > m.max() { m.max() } else { s }
}

fn (m Model) ms_until(from u64, target u64) u64 {
	mut s := from
	mut n := u64(0)
	for s < target {
		s += u64(m.rate)
		n++
	}
	return n
}

fn (m Model) idx(name string) int {
	for i, k in m.keys {
		if k.name == name {
			return i
		}
	}
	return -1
}

fn (mut m Model) prune(now u64) int {
	mut out := []MKey{}
	for k in m.keys {
		if m.bal(k, now) < m.max() {
			out << k
		}
	}
	n := m.keys.len - out.len
	m.keys = out
	return n
}

fn (m Model) full_exists(now u64) bool {
	for k in m.keys {
		if m.bal(k, now) == m.max() {
			return true
		}
	}
	return false
}

fn (mut m Model) allow(name string, cost int, now u64, commit bool) ?Decision {
	if now < m.now {
		return none
	}
	i := m.idx(name)
	if i < 0 && cost > 0 && m.keys.len >= m.maxk && !m.full_exists(now) {
		return none
	}
	s := if i >= 0 { m.bal(m.keys[i], now) } else { m.max() }
	need := u64(cost) * m.window
	ok := s >= need
	post := if ok { s - need } else { s }
	d := Decision{
		allowed:        ok
		remaining:      int(post / m.window)
		retry_after_ms: if ok { u64(0) } else { m.ms_until(s, need) }
		reset_after_ms: m.ms_until(post, m.max())
		cost:           cost
	}
	if commit {
		m.now = now
		if i >= 0 {
			m.keys[i] = MKey{name, post, now}
		} else if cost > 0 {
			if m.keys.len >= m.maxk {
				m.prune(now)
			}
			m.keys << MKey{name, post, now}
		}
	}
	return d
}

struct Rng {
mut:
	s u64
}

fn (mut r Rng) below(n int) int {
	r.s ^= r.s << 13
	r.s ^= r.s >> 7
	r.s ^= r.s << 17
	return int((r.s >> 11) % u64(n))
}

fn same(a Decision, b Decision) bool {
	return a.allowed == b.allowed && a.remaining == b.remaining
		&& a.retry_after_ms == b.retry_after_ms && a.reset_after_ms == b.reset_after_ms
		&& a.cost == b.cost
}

fn test_random_oracle() ! {
	names := ['a', 'b', 'c', 'd', 'e', 'f']
	mut r := Rng{
		s: 0x9E3779B97F4A7C15
	}
	mut steps := 0
	for _ in 0 .. 6 {
		capa := 1 + r.below(6)
		rate := 1 + r.below(5)
		window := u64(1 + r.below(7))
		maxk := 1 + r.below(4)
		mut l := mk(capa, rate, window, maxk)
		mut m := Model{
			capa:   capa
			rate:   rate
			window: window
			maxk:   maxk
		}
		for _ in 0 .. 1000 {
			steps++
			name := names[r.below(names.len)]
			step := r.below(25)
			mut now := m.now + u64(if step < 3 { 0 } else { step })
			if r.below(16) == 0 && m.now > 0 {
				now = m.now - 1
			}
			cost := r.below(capa + 1)
			match r.below(10) {
				0...5 {
					want := m.allow(name, cost, now, true)
					if w := want {
						got := l.allow(name, cost, now)!
						assert same(got, w)
					} else {
						assert fails_allow(mut l, name, cost, now)
					}
				}
				6, 7 {
					want := m.allow(name, cost, now, false)
					if w := want {
						assert same(l.peek(name, cost, now)!, w)
					} else {
						if _ := l.peek(name, cost, now) {
							assert false
						}
					}
				}
				8 {
					i := m.idx(name)
					if i < 0 || now < m.now {
						if _ := l.refund(name, cost, now) {
							assert false
						}
					} else {
						s := m.bal(m.keys[i], now) + u64(cost) * window
						post := if s > m.max() { m.max() } else { s }
						m.keys[i] = MKey{name, post, now}
						m.now = now
						assert l.refund(name, cost, now)! == int(post / window)
					}
				}
				else {
					if r.below(2) == 0 {
						assert l.reset_key(name)! == (m.idx(name) >= 0)
						i := m.idx(name)
						if i >= 0 {
							m.keys.delete(i)
						}
					} else if now >= m.now {
						assert l.prune_full(now)! == m.prune(now)
						m.now = now
					}
				}
			}
			assert l.active_keys() == m.keys.len
			assert l.last_now_ms() == m.now
		}
	}
	assert steps == 6000
}
