# ratelimit

Opt-in, zero-import, deterministic token-bucket rate limiter for UI event throttling, API guards, and AI-agent tool-call quotas. The caller supplies a logical `now_ms` (no clock is read), and balances are exact integers, with no floats and no drift.

`allow`, `refund`, and `prune_full` require a non-decreasing `now_ms` and advance `last_now_ms`. `peek` requires `now_ms >= last_now_ms` too but does not advance it, and `reset_key` takes no time. A failed call changes nothing.

`rate_tokens` per `window_ms` refill continuously up to `capacity`. For a refused call, `retry_after_ms` is the fewest whole milliseconds until `cost` tokens are there. For an allowed call it is 0, even when it leaves `remaining` at 0. `reset_after_ms` is the fewest whole milliseconds until the bucket is full.

When all `max_keys` slots are taken, a new key that asks for tokens first drops every bucket that is full again. If none is full, the call returns an error, so a flood of dummy keys cannot evict a throttled key and reset its limit. A key dropped here or by `prune_full` counts as new: it starts full on a later `allow` or `peek`, `refund` returns an error, and `reset_key` returns false. While a full key is still tracked, `refund` works and `reset_key` returns true.

`Limiter{}` and JSON-decoded values return an error from every method except `active_keys` and `last_now_ms`, which return 0. Copies (`mut b := a`) never alias.

```v
import ui2.ratelimit

mut l := ratelimit.new(ratelimit.Config{
	capacity:    5
	rate_tokens: 10
	window_ms:   1000
})!
d := l.allow('agent:search', 1, 0)!
assert d.allowed && d.remaining == 4
p := l.peek('agent:search', 5, 0)!
assert !p.allowed && p.retry_after_ms == 100
assert l.refund('agent:search', 1, 0)! == 5
```
