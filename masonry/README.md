# masonry

Opt-in integer multi-column masonry card layout (`import ui2.masonry`): no floats, deterministic, identical on 32-bit and 64-bit `int`.

- Bounds, all inclusive: container_width, min_col_width and card height are 1 through 1000000; max_cols and col_span are 1 through 64; col_gutter, row_gutter and padding are 0 through 512. A Wall holds at most 4096 cards, and container_width - 2 * padding must be at least 1.
- Ids are strict UTF-8, 1 through 64 bytes, both included; C0 controls, DEL, C1 controls, the 25 Unicode White_Space code points and the 12 bidirectional controls are rejected.
- Errors are fixed ASCII text and never echo input; a failed mutator changes nothing. `new` and `set_width`: invalid options. `add`: invalid card, duplicate id, or 4096 cards already held. `update_height`: invalid id or height, unknown id.
- `remove` returns false for an unknown valid id. On an initialized Wall, `remove` errors only on an invalid id, and `clear` and `layout` never error. `len()` never errors.
- A zero `Wall{}` or a JSON-decoded Wall (every private field is `@[skip]`) is uninitialized: `len()` is 0 and every other method returns `masonry: wall not initialized`.
- `visible_in_y(top, bottom)` errors if top > bottom, returns an empty array for equal bounds, else the cards overlapping `[top, bottom)` in layout order. `hit_test(x, y)` errors with `masonry: no card at point` on a miss.
- Columns: the largest k (1 through max_cols) with 2*padding + k*min_col_width + (k-1)*col_gutter <= container_width, or 1 when no k fits (that column is narrower than min_col_width); leftover pixels (column area modulo k) widen the first columns by 1 px each, so there is no gap. Cards go to the shortest span of columns, leftmost on ties; y and content_height are i64.
- Copies: `mut b := a` shares the card array at first. `add`, `update_height` and `remove` edit a clone of it, `clear` installs a new empty array and `set_width` changes only the options, so editing either copy never changes the other. Cost: add, update_height and remove are O(n), clear and set_width O(1); layout, visible_in_y and hit_test recompute the layout in O(n * columns * span) on every call.

```v
module main

import ui2.masonry

fn main() {
	mut w := masonry.new(masonry.Options{ container_width: 320, min_col_width: 100, col_gutter: 10 })!
	w.add(masonry.Card{ id: 'a', height: 50 })!
	w.add(masonry.Card{ id: 'b', height: 30, col_span: 2 })!
	l := w.layout()!
	if l.col_count != 3 || l.placements[1].col != 1 || l.placements[1].width != 210 { panic('layout') }
	if w.hit_test(110, 0)! != 'b' || w.hit_test(0, 49)! != 'a' { panic('hit') }
	if w.visible_in_y(40, 60)!.len != 1 { panic('range') }
}
```
