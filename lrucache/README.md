# lrucache

- `import ui2.lrucache`: opt-in LRU cache bounded by entry count and weight on a caller-supplied logical clock. All ranges are "low through high inclusive": `max_entries` 1 through 16384 (default 256); `max_weight` 1 through 1000000000000 (default 16777216); entry weight 1 through `max_weight`; key 1 through 256 bytes; value 0 through 65536 bytes; `now_ms` and `default_ttl_ms` 0 through 4000000000000000. `ttl_ms` is -1 (use `default_ttl_ms`), 0 (never expires) or 1 through 4000000000000000; `now_ms` plus the TTL in effect (`default_ttl_ms` when `ttl_ms` is -1) must also be at most 4000000000000000; expired means `now_ms >= expires_at_ms`.
- Keys and values are strict RFC 3629 UTF-8. Keys reject C0, DEL, C1, all 25 Unicode `White_Space` points and the 12 bidirectional controls (U+061C, U+200E-200F, U+202A-202E, U+2066-2069). Values allow tab, LF and CR and reject other C0, DEL, C1 and the same 12 controls.
- `put`, `get`, `peek`, `pin` and `prune_expired` refuse a `now_ms` below the cache's stored clock. Only `put`, `get`, `pin` and `prune_expired` advance that clock; `peek` checks it without advancing it, and `remove` and `clear` never touch it.
- Errors are fixed strings that never echo input, and a refused call changes nothing (clock and counters included), except that a `get` miss returns an error while still counting the miss, advancing the clock and removing an expired entry. `Cache{}` and a JSON-decoded `Cache` are uninitialized: every fallible method returns `cache not initialized`; `len` and `stats` return zeros and `keys_mru` returns empty.
- `put` purges expired entries, keeps the pin of a live key, promotes it to most recent, then evicts least recent unpinned entries, failing if pinned entries block it. `get` promotes and counts hits and misses; `peek` is read-only; `clear` keeps counters and the clock; `len`, `stats` and `keys_mru` include expired entries not yet purged.
- After `mut b := a`, mutators replace the entry slice before writing (copies share storage until edited), so editing `a` leaves `b` unchanged and editing `b` leaves `a` unchanged. Every operation except `len` and `clear` scans the entries in O(n) time (at most 16384 entries).

```v
module main

import ui2.lrucache

fn main() {
	mut c := lrucache.new(lrucache.Options{ max_entries: 1 }) or { panic('new') }
	c.put('a', 'one', 1, 0, 10) or { panic('put a') }
	c.put('b', 'two', 1, 0, 11) or { panic('put b') }
	if c.keys_mru().join(',') != 'b' {
		panic('a should be evicted')
	}
	e := c.get('b', 12) or { panic('get b') }
	if e.value != 'two' {
		panic('wrong value')
	}
}
```
