# tokenbudget

Opt-in, zero-import, pure-V integer budget allocator for prompt and context-window tokens, pane space and cache quotas. It uses no floats and every unit is accounted for: `total_allocated + unallocated == budget`.

```v
import ui2.tokenbudget

fn main() {
	mut b := tokenbudget.new(tokenbudget.Options{})!
	b.add(tokenbudget.ItemSpec{ id: 'system', priority: 9, desired: 800, pinned: true })!
	b.add(tokenbudget.ItemSpec{ id: 'history', priority: 5, desired: 6000, min_units: 500, weight: 3 })!
	b.add(tokenbudget.ItemSpec{ id: 'docs', priority: 5, desired: 4000 })!
	plan := b.allocate(6800)!
	for a in plan.allocations {
		println('${a.id}: ${a.allocated}/${a.desired} ${a.status}')
	}
}
```

Pinned items are funded first (priority descending, then insertion order); a short budget yields `.pinned_shortfall` and `plan.pinned_shortfall`. Unpinned items are funded one priority tier at a time, highest first. A tier that fits gets its `desired` in full.

Otherwise items are admitted in insertion order only if their `min_units` still fit, so no unpinned item lands strictly between 0 and `min_units`. The rest is split by `weight` with exact integer water-filling, capped at `desired`. Units left by rounding go out one unit each, heaviest first, ties to the earlier item, so nothing is wasted while an admitted item is below `desired`.

A `Budget` starts empty and holds up to `max_items` items (configured capacity of 1..1,024, 256 by default). `allocate` takes 0..`max_units` (1073741824) units. Ids are 1..128 bytes of strict UTF-8 without control characters, bidi controls or White_Space. `remove` returns an error for a malformed id and `false` for an unknown one; `item` returns `none` for both. `desired` is 0..`max_units`, `min_units` is 0..`desired`, `weight` is 1..10000.

On a zero-value or JSON-decoded `Budget`, `allocate` and every mutator return an error, while `item`, `items` and `len` return `none`, an empty array and 0. Copies (`mut b := a`) are independent: every mutator writes a new slice without aliasing, and `items()` returns a copy.
