# fsm

`ui2.fsm` provides a deterministic, validated finite state machine (`Machine`) for UI workflows and agent-inspectable state charts, including guarded transitions, wildcard fallbacks, copy-on-write bounded history, static reachability/dead-end analysis, and BFS shortest-path planning. It is opt-in, has zero imports, and keeps no global mutable state.

## Example

```v
import ui2.fsm

fn main() {
	mut m := fsm.new_machine(fsm.MachineSpec{
		initial:      'idle'
		states:       ['idle', 'loading', 'ready', 'done']
		final_states: ['done']
		transitions:  [
			fsm.TransitionSpec{ from: 'idle', event: 'fetch', to: 'loading', action: 'start_req' },
			fsm.TransitionSpec{ from: 'loading', event: 'ok', to: 'ready', guard: 'valid' },
			fsm.TransitionSpec{ from: 'loading', event: 'ok', to: 'idle' },
			fsm.TransitionSpec{ from: '*', event: 'close', to: 'done' },
		]
	})!
	res := m.send('fetch', {})!
	assert res.to == 'loading' && res.action == 'start_req'
	assert m.available_events({ 'valid': true })! == ['close', 'ok']
	assert m.shortest_path('done')!.len == 1
}
```

## Semantics

- **Precedence and determinism:** Exact `from == state()` transitions take precedence over wildcard `from == '*'` transitions. Within each tier, enabled guarded transitions outrank the unguarded fallback; if multiple guarded transitions match simultaneously, `send`, `can`, and `available_events` fail closed instead of guessing.
- **Validation and bounds:** `new_machine` enforces `max_states` (256), `max_transitions` (1024), `max_history` (1024), unique states, valid `initial`/`final_states`/targets, no outgoing transitions from final states, unique `(from, event, guard)` keys, and UTF-8 / control / Unicode `White_Space` identifier rules; `send`, `can`, and `available_events` enforce `max_guards` (128).
- **Introspection and isolation:** `available_events`, `reachable_states`, `dead_end_states`, and `shortest_path` expose static and runtime workflow structure for tests and agents. `send` and `reset` copy history on write so value copies stay isolated.
