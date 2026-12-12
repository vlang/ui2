# `ui2.gesture`

Opt-in pure-V deterministic pointer gesture recognizer and simultaneous-gesture arbitrator (`import ui2.gesture`), using only stdlib `math` and zero global mutable state.

## Usage

```v
import ui2.gesture

mut rec := gesture.new_recognizer(gesture.Config{}, [.tap, .double_tap, .pan, .swipe, .long_press])!
_ = rec.feed(gesture.PointerEvent{ pointer_id: 1, phase: .down, x: 40, y: 40, time_ms: 100 })!
_ = rec.feed(gesture.PointerEvent{ pointer_id: 1, phase: .up, x: 42, y: 41, time_ms: 140 })!
// Wait past double_tap_interval_ms (300 ms) to disambiguate single tap from double tap:
events := rec.tick(450)!
assert events.len == 1 && events[0].kind == .tap && events[0].tap_count == 1
```

## Semantics

- **Arbitration**: When both `.tap` and `.double_tap` are enabled, the first release defers `.tap` until `tick(now_ms)` passes `double_tap_interval_ms` or a second interaction falls outside the window/distance or transitions into slop, pan, swipe, long-press, or cancel (flushing the completed first `.tap` in chronological order); a matching second tap emits `.double_tap` and suppresses single `.tap`. When only `.tap` is enabled, `.tap` fires immediately on `.up`.
- **Pan, Swipe, and Long-Press**: Movement past `tap_slop` cancels tap and long-press eligibility; crossing `pan_threshold` begins `.pan` (`.began`/`.changed`/`.ended`/`.cancelled`); releasing past `swipe_min_distance` within `swipe_max_ms` emits `.swipe` with cardinal `Direction` (exact 45-degree diagonals break horizontally, alongside `.pan` `.ended` if a pan was active); holding within `tap_slop` until `tick(now_ms)` reaches `long_press_ms` emits `.long_press` (`.recognized`/`.ended`/`.cancelled`) and suppresses subsequent pan, swipe, and tap for that press. `tick(now_ms)` advances logical time without distorting pointer step velocity.
- **Velocity**: `vx` and `vy` are in pixels per second: velocity since the previous pointer sample (step velocity) for `.pan`, whole-gesture average for `.swipe`, and `0.0` for `.cancelled`.
- **Timing**: `feed` does not fire long-presses. When long-press or tap expiry matters, call `tick(now_ms)` before feeding a later pointer sample.
- **Safety & Isolation**: Logical `time_ms` must be non-negative and monotonically non-decreasing across `feed` and `tick` until `reset()`. Secondary `pointer_id` events are ignored while a primary pointer is active. Cancelled pan and long-press events report the last tracked pointer coordinates. Zero-value `Recognizer{}`, empty kind lists, non-finite coordinates or thresholds, non-positive thresholds, backward timestamps, and `f64` delta, distance, or velocity overflows fail closed without mutating state; all emitted `GestureEvent` floats are guaranteed finite. `Recognizer` is a pure value struct with full value-copy isolation.
