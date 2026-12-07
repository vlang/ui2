# `ui2.tasks`

Opt-in pure-V async task scope and one-shot cancellation token ledger (`import ui2.tasks`) for rejecting stale async results across re-queries, view revisions, and surface disposal, with zero imports and zero global mutable state.

## Usage

```v
import ui2.tasks

mut scope := tasks.new_scope('search-panel')!
first := scope.begin('query')!
second := scope.begin('query')!
assert !scope.claim(first)!  // superseded by second
assert scope.claim(second)!  // commits once
assert !scope.claim(second)! // cannot replay
```

## Semantics

- **Superseding & One-Shot Commit**: calling `begin(key)` supersedes any earlier pending token for `key`. `is_current(token)` inspects without consuming; `claim(token)` validates and consumes `key` in one step on a caller-serialized `Scope` (such as on the UI thread; `Scope` has no internal locking, threads, channels, or timers) so stale or replayed results return `false`.
- **Revisions & Disposal**: `advance_revision()` increments the monotonic revision and invalidates all pending tokens; `dispose()` permanently closes the scope so later `begin` / `advance_revision` calls fail closed and prior tokens return `false`.
- **Isolation & Bounds**: `Scope` copies its pending map on write across value copies, rejects tokens minted for another `scope_id`, enforces `max_pending` (1024 active keys, permitting in-place superseding of existing keys at capacity), and validates UTF-8 identifiers without Unicode `White_Space` or C0/DEL/C1 controls. Because `Scope` keeps no global state, `new_scope` starts deterministically at revision `0` and serial `0`; pass a unique `scope_id` per surface instance (such as `'search-panel#2'`) when reopening a disposed surface.
