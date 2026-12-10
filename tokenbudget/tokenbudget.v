module tokenbudget

// Integer budget allocator: pinned items first, then unpinned tiers by priority.

pub const default_max_items = 256
pub const max_items_limit = 1024
pub const max_id_bytes = 128
// Keeps every i64 sum and product over max_items_limit items far from overflow.
pub const max_units = 1073741824
const max_weight = 10000
// UTF-8 length by lead nibble 0xC..0xF; a value below seq_min is overlong.
const seq_len = [2, 2, 3, 4]!
const seq_min = [0x80, 0x800, 0x10000]!
// ALM, Ogham space, LRM, RLM, medium math space, ideographic space.
const lone_forbidden = [0x061C, 0x1680, 0x200E, 0x200F, 0x205F, 0x3000]!

// Ordered so the zero value is the safest outcome.
pub enum FitStatus {
	evicted
	partial
	full
	pinned_shortfall
}

pub struct Options {
pub:
	max_items int = default_max_items
}

pub struct ItemSpec {
pub:
	id        string
	priority  int
	desired   int
	min_units int
	weight    int = 1
	pinned    bool
}

pub struct Item {
pub:
	id        string
	priority  int
	desired   int
	min_units int
	weight    int
	pinned    bool
}

pub struct Allocation {
pub:
	id        string
	priority  int
	desired   int
	min_units int
	allocated int
	pinned    bool
	status    FitStatus
}

pub struct Plan {
pub:
	budget           int
	total_desired    i64
	total_allocated  int
	unallocated      int
	pinned_shortfall bool
	allocations      []Allocation
}

// Budget fails closed: zero or JSON-decoded values have no private state.
pub struct Budget {
mut:
	initialized bool   @[skip]
	max_items   int    @[skip]
	list        []Item @[skip]
}

// new creates an empty budget holding at most opts.max_items items.
pub fn new(opts Options) !Budget {
	if opts.max_items < 1 || opts.max_items > max_items_limit {
		return error('tokenbudget: max_items out of range')
	}
	return Budget{
		initialized: true
		max_items:   opts.max_items
	}
}

fn (b &Budget) ready() ! {
	if !b.initialized || b.max_items < 1 || b.max_items > max_items_limit {
		return error('tokenbudget: budget is not initialized')
	}
}

fn (b &Budget) index_of(id string) int {
	for i, it in b.list {
		if it.id == id {
			return i
		}
	}
	return -1
}

// add clones the slice first so `mut b := a` never aliases storage.
pub fn (mut b Budget) add(spec ItemSpec) ! {
	b.ready()!
	it := validated(spec)!
	if b.list.len >= b.max_items || b.index_of(spec.id) >= 0 {
		return error('tokenbudget: item limit reached or duplicate id')
	}
	mut next := b.list.clone()
	next << it
	b.list = next
}

// update keeps the insertion position, which drives tie-breaking.
pub fn (mut b Budget) update(spec ItemSpec) ! {
	b.ready()!
	it := validated(spec)!
	idx := b.index_of(spec.id)
	if idx < 0 {
		return error('tokenbudget: unknown id')
	}
	mut next := b.list.clone()
	next[idx] = it
	b.list = next
}

// remove reports whether id existed; a malformed id is an error.
pub fn (mut b Budget) remove(id string) !bool {
	b.ready()!
	if !valid_id(id) {
		return error('tokenbudget: invalid id')
	}
	idx := b.index_of(id)
	if idx < 0 {
		return false
	}
	mut next := b.list.clone()
	next.delete(idx)
	b.list = next
	return true
}

// clear drops every item and returns how many there were.
pub fn (mut b Budget) clear() !int {
	b.ready()!
	n := b.list.len
	b.list = []Item{}
	return n
}

// item returns a copy of the item with this id.
pub fn (b &Budget) item(id string) ?Item {
	idx := b.index_of(id)
	return if idx >= 0 { b.list[idx] } else { none }
}

// items returns a copy of all items in insertion order.
pub fn (b &Budget) items() []Item {
	return b.list.clone()
}

// len is the number of items.
pub fn (b &Budget) len() int {
	return b.list.len
}

// allocate plans total_budget units; allocations keep insertion order.
pub fn (b &Budget) allocate(total_budget int) !Plan {
	b.ready()!
	if total_budget < 0 || total_budget > max_units {
		return error('tokenbudget: total budget out of range')
	}
	mut order := []int{len: b.list.len, init: index}
	sort_idx(b.list, mut order, false)
	mut got := []int{len: b.list.len}
	mut remaining := total_budget
	// Phase 1: pinned items never compete with unpinned ones for the budget.
	for idx in order {
		if b.list[idx].pinned {
			got[idx] = if remaining < b.list[idx].desired { remaining } else { b.list[idx].desired }
			remaining -= got[idx]
		}
	}
	// Phase 2: one tier per distinct priority, highest first.
	mut s := 0
	for s < order.len {
		mut tier := []int{}
		mut e := s
		for e < order.len && b.list[order[e]].priority == b.list[order[s]].priority {
			if !b.list[order[e]].pinned {
				tier << order[e]
			}
			e++
		}
		remaining -= fill_tier(b.list, tier, mut got, remaining)
		s = e
	}
	mut allocs := []Allocation{cap: b.list.len}
	mut total_desired := i64(0)
	mut total_allocated := 0
	mut shortfall := false
	for i, it in b.list {
		short := it.pinned && got[i] < it.desired
		total_desired += i64(it.desired)
		total_allocated += got[i]
		shortfall = shortfall || short
		status := if short { FitStatus.pinned_shortfall } else { fit_status(got[i], it.desired) }
		allocs << Allocation{it.id, it.priority, it.desired, it.min_units, got[i], it.pinned, status}
	}
	return Plan{total_budget, total_desired, total_allocated, remaining, shortfall, allocs}
}

// fill_tier funds one priority tier and returns the units it consumed.
fn fill_tier(list []Item, tier []int, mut got []int, budget int) int {
	mut sum := i64(0)
	for i in tier {
		sum += i64(list[i].desired)
	}
	mut pool := budget
	if i64(budget) >= sum {
		for i in tier {
			got[i] = list[i].desired
		}
		return int(sum)
	}
	// Reserving min_units on admission makes every grant 0 or at least min_units.
	mut admitted := []int{}
	for i in tier {
		if list[i].min_units <= pool {
			got[i] = list[i].min_units
			pool -= list[i].min_units
			admitted << i
		}
	}
	return budget - water_fill(list, admitted, mut got, pool)
}

fn fit_status(allocated int, desired int) FitStatus {
	if allocated >= desired {
		return .full
	}
	return if allocated > 0 { FitStatus.partial } else { FitStatus.evicted }
}

// water_fill splits pool by weight, capped at desired; returns the leftover.
fn water_fill(list []Item, admitted []int, mut got []int, budget int) int {
	mut pool := budget
	for pool > 0 {
		mut active := []int{}
		mut sum_w := i64(0)
		for i in admitted {
			if got[i] < list[i].desired {
				active << i
				sum_w += i64(list[i].weight)
			}
		}
		if active.len == 0 {
			break
		}
		// Cap items whose exact share reaches desired, then re-split the rest.
		mut spent := 0
		for i in active {
			room := list[i].desired - got[i]
			if i64(pool) * i64(list[i].weight) >= i64(room) * sum_w {
				got[i] += room
				spent += room
			}
		}
		if spent == 0 {
			for i in active {
				share := int(i64(pool) * i64(list[i].weight) / sum_w)
				got[i] += share
				spent += share
			}
			// Fewer than active.len units remain; every active item has room >= 1.
			sort_idx(list, mut active, true)
			for k in 0 .. pool - spent {
				got[active[k]]++
			}
			return 0
		}
		pool -= spent
	}
	return pool
}

// sort_idx is a stable insertion sort, descending: ties keep insertion order.
fn sort_idx(list []Item, mut r []int, by_weight bool) {
	for i in 1 .. r.len {
		mut j := i
		for j > 0 && list[r[j - 1]].key(by_weight) < list[r[j]].key(by_weight) {
			r[j - 1], r[j] = r[j], r[j - 1]
			j--
		}
	}
}

fn (it Item) key(by_weight bool) int {
	return if by_weight { it.weight } else { it.priority }
}

// Error texts are fixed strings: rejected input is never echoed back.
fn validated(spec ItemSpec) !Item {
	if !valid_id(spec.id) {
		return error('tokenbudget: invalid id')
	}
	if spec.desired < 0 || spec.desired > max_units || spec.min_units < 0
		|| spec.min_units > spec.desired || spec.weight < 1 || spec.weight > max_weight {
		return error('tokenbudget: units or weight out of range')
	}
	return Item{spec.id, spec.priority, spec.desired, spec.min_units, spec.weight, spec.pinned}
}

// Hidden direction marks and odd spaces enable spoofed ids.
fn valid_id(id string) bool {
	if id == '' || id.len > max_id_bytes {
		return false
	}
	mut i := 0
	for i < id.len {
		cp, n := decode_rune(id, i)
		if n == 0 || cp <= 0x20 || (cp >= 0x7F && cp <= 0xA0) || (cp >= 0x2000 && cp <= 0x200A)
			|| (cp >= 0x2028 && cp <= 0x202F) || (cp >= 0x2066 && cp <= 0x2069)
			|| cp in lone_forbidden {
			return false
		}
		i += n
	}
	return true
}

// decode_rune decodes one strict RFC 3629 sequence; length 0 means invalid.
fn decode_rune(s string, i int) (int, int) {
	b0 := int(s[i])
	if b0 < 0x80 {
		return b0, 1
	}
	if b0 < 0xC2 || b0 > 0xF4 {
		return 0, 0
	}
	n := seq_len[(b0 >> 4) - 0xC]
	if n > s.len - i {
		return 0, 0
	}
	mut cp := b0 & (0x7F >> n)
	for k in 1 .. n {
		b := int(s[i + k])
		if b & 0xC0 != 0x80 {
			return 0, 0
		}
		cp = cp * 64 + (b & 0x3F)
	}
	if cp < seq_min[n - 2] || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) {
		return 0, 0
	}
	return cp, n
}
