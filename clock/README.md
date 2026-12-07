# clock

`ui2.clock` provides a deterministic logical-time `VirtualClock` (one-shot `after`, `debounce`, leading+trailing `throttle`, `cancel`/`cancel_key`, `advance`/`advance_to`/`step_next`) and a bounded catch-up `FixedRateDomain` for deterministic UI scheduling and zero-sleep headless testing. It is opt-in, has zero imports, and keeps no global mutable state.

## Example

```v
import ui2.clock

fn main() {
	mut c := clock.new_clock(0)!
	c.debounce(150, 'search', 'v')!
	c.advance(100)!
	c.debounce(150, 'search', 'vlang')! // resets deadline to 250 ms
	assert c.advance(100)!.len == 0
	due := c.advance(50)!
	assert due.len == 1 && due[0].payload == 'vlang' && due[0].scheduled_ms == 250
}
```

## Semantics

- **Deterministic ordering and isolation:** `VirtualClock` fires due timers sorted by `(scheduled_ms, id)`, rejects negative durations, backward time jumps, and `i64` deadline overflows, caps pending timers and active throttle keys at `max_timers` (4096), copies on write across value copies, and releases backing storage when drained or emptied.
- **Debounce and throttle:** `debounce(delay_ms, key, payload)` replaces any pending timer for `key` with a fresh deadline at `now_ms() + delay_ms`. `throttle(interval_ms, key, payload)` returns a `ThrottleResult`: outside cooldown it fires immediately (`fired: true`, `event` set); inside cooldown it coalesces calls into one trailing timer at the cooldown boundary (`fired: false`, `trailing_id` set) and advances the cooldown window from `scheduled_ms` when fired.
- **Bounded fixed-rate domain:** `new_fixed_rate(period_ms, max_catch_up, origin_ms)` tracks a monotonic step grid and `drain(at_ms)` returns at most `max_catch_up` (`0..4096`) newest grid timestamps while reporting older skipped ticks explicitly in `dropped_steps`.
- **Validation:** Non-empty timer keys reject invalid UTF-8, ASCII and Unicode `White_Space`, and C0/DEL/C1 controls; payloads reject invalid UTF-8 and disallowed controls (allowing `\t`, `\n`, `\r`).
