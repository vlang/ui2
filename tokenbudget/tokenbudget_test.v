module tokenbudget

import x.json2

fn sp(id string, priority int, desired int, min_units int, weight int, pinned bool) ItemSpec {
	return ItemSpec{
		id:        id
		priority:  priority
		desired:   desired
		min_units: min_units
		weight:    weight
		pinned:    pinned
	}
}

fn mk(specs []ItemSpec) Budget {
	mut b := new(Options{}) or { panic(err) }
	for s in specs {
		b.add(s) or { panic(err) }
	}
	return b
}

fn amounts(p Plan) []int {
	mut r := []int{}
	for a in p.allocations {
		r << a.allocated
	}
	return r
}

fn check_conservation(p Plan) {
	mut sum := 0
	for a in p.allocations {
		sum += a.allocated
		assert a.allocated >= 0 && a.allocated <= a.desired
	}
	assert sum == p.total_allocated
	assert p.total_allocated + p.unallocated == p.budget
}

fn cp_str(cp int) string {
	mut r := []u8{}
	if cp < 0x80 {
		r << u8(cp)
	} else if cp < 0x800 {
		r << u8(0xC0 | (cp >> 6))
		r << u8(0x80 | (cp & 0x3F))
	} else if cp < 0x10000 {
		r << u8(0xE0 | (cp >> 12))
		r << u8(0x80 | ((cp >> 6) & 0x3F))
		r << u8(0x80 | (cp & 0x3F))
	} else {
		r << u8(0xF0 | (cp >> 18))
		r << u8(0x80 | ((cp >> 12) & 0x3F))
		r << u8(0x80 | ((cp >> 6) & 0x3F))
		r << u8(0x80 | (cp & 0x3F))
	}
	return r.bytestr()
}

fn raw(bytes []u8) string {
	return bytes.bytestr()
}

fn test_pinned_first_and_shortfall() {
	b := mk([sp('low', 1, 60, 0, 1, true), sp('high', 5, 70, 0, 1, true),
		sp('free', 9, 50, 0, 1, false)])
	p := b.allocate(100)!
	assert amounts(p) == [30, 70, 0]
	assert p.allocations[0].status == .pinned_shortfall
	assert p.allocations[1].status == .full
	assert p.allocations[2].status == .evicted
	assert p.pinned_shortfall
	assert p.unallocated == 0
	assert p.total_desired == 180
	check_conservation(p)
	// Zero budget: pinned items starve, a zero-desired pinned item is still full.
	z := mk([sp('a', 0, 5, 0, 1, true), sp('b', 0, 0, 0, 1, true)]).allocate(0)!
	assert amounts(z) == [0, 0]
	assert z.allocations[0].status == .pinned_shortfall
	assert z.allocations[1].status == .full
	// Equal priority resolves by insertion order.
	e := mk([sp('x', 3, 10, 0, 1, true), sp('y', 3, 10, 0, 1, true)]).allocate(12)!
	assert amounts(e) == [10, 2]
	f := mk([sp('x', 3, 10, 0, 1, true), sp('y', 4, 5, 0, 1, true)]).allocate(100)!
	assert !f.pinned_shortfall
	assert f.unallocated == 85
}

fn test_priority_tiers() {
	b := mk([sp('c', 0, 30, 0, 1, false), sp('a', 2, 30, 0, 1, false), sp('b', 1, 30, 0, 1, false)])
	p := b.allocate(70)!
	assert amounts(p) == [10, 30, 30]
	assert p.allocations[0].id == 'c'
	assert p.allocations[0].status == .partial
	assert p.allocations[1].status == .full
	assert amounts(b.allocate(0)!) == [0, 0, 0]
	assert b.allocate(0)!.allocations[1].status == .evicted
	assert amounts(b.allocate(1000)!) == [30, 30, 30]
	assert b.allocate(1000)!.unallocated == 910
	// Pinned items do not take part in tiers; negative priorities sort last.
	m := mk([sp('n', -5, 10, 0, 1, false), sp('p', 100, 10, 0, 1, true)])
	assert amounts(m.allocate(15)!) == [5, 10]
	// Zero-desired unpinned items are full without spending anything.
	zd := mk([sp('z', 1, 0, 0, 1, false)]).allocate(0)!
	assert zd.allocations[0].status == .full
}

fn test_min_units_admission() {
	b := mk([sp('a', 1, 10, 10, 1, false), sp('b', 1, 10, 10, 1, false), sp('c', 1, 10, 0, 1, false)])
	p := b.allocate(15)!
	assert amounts(p) == [10, 0, 5]
	assert p.allocations[1].status == .evicted
	assert p.allocations[2].status == .partial
	// A floor funds before the weighted split, never partially.
	w := mk([sp('a', 1, 20, 5, 1, false), sp('b', 1, 20, 0, 1, false)]).allocate(11)!
	assert amounts(w) == [8, 3]
	for budget in 0 .. 40 {
		q := mk([sp('a', 1, 20, 7, 1, false), sp('b', 1, 20, 9, 2, false)]).allocate(budget)!
		for a in q.allocations {
			assert a.allocated == 0 || a.allocated >= a.min_units
		}
		check_conservation(q)
	}
}

fn test_weighted_water_filling() {
	assert amounts(mk([sp('a', 1, 100, 0, 3, false), sp('b', 1, 100, 0, 1, false)]).allocate(10)!) == [
		8,
		2,
	]
	assert amounts(mk([sp('a', 1, 100, 0, 1, false), sp('b', 1, 100, 0, 1, false),
		sp('c', 1, 100, 0, 1, false)]).allocate(10)!) == [4, 3, 3]
	// Capped shares are redistributed to the items that still have room.
	assert amounts(mk([sp('a', 1, 2, 0, 1, false), sp('b', 1, 100, 0, 1, false)]).allocate(10)!) == [
		2,
		8,
	]
	// Zero-sum slack: a single unit goes to the heavier item even when later.
	assert amounts(mk([sp('a', 1, 9, 0, 1, false), sp('b', 1, 9, 0, 2, false)]).allocate(1)!) == [
		0,
		1,
	]
	for budget in 0 .. 60 {
		p := mk([sp('a', 1, 17, 0, 3, false), sp('b', 1, 5, 0, 7, false), sp('c', 1, 40, 0, 1, false)]).allocate(budget)!
		assert p.total_allocated == budget
		check_conservation(p)
	}
}

// split funds one unpinned tier without floors; weights and caps are parallel.
fn split(weights []int, caps []int, budget int) []int {
	mut specs := []ItemSpec{}
	for i, w in weights {
		specs << sp('i${i}', 1, caps[i], 0, w, false)
	}
	p := mk(specs).allocate(budget) or { panic(err) }
	return amounts(p)
}

fn test_remainder_one_unit_each() {
	wide := [100, 100, 100, 100, 100, 100]
	assert split([1, 1, 2], wide, 3) == [1, 0, 2]
	assert split([2, 1, 1], wide, 3) == [2, 1, 0]
	assert split([2, 1, 1], wide, 4) == [2, 1, 1]
	assert split([2, 1, 1, 1, 1, 1], wide, 5) == [2, 1, 1, 1, 0, 0]
	// Rounding starts over for each budget, so one more unit can move a rounded one.
	assert split([4, 3, 2], wide, 4) == [2, 2, 0]
	assert split([4, 3, 2], wide, 5) == [3, 1, 1]
	// One heavy item among many: its share is just under 2 of 1,024, then 2 of 1,025.
	mut b := new(Options{ max_items: max_items_limit })!
	for i in 0 .. max_items_limit {
		b.add(sp('i${i}', 1, max_units, 0, if i == 0 { 2 } else { 1 }, false))!
	}
	short := amounts(b.allocate(max_items_limit)!)
	assert short[0] == 2 && short[1] == 1
	assert short[max_items_limit - 2] == 1 && short[max_items_limit - 1] == 0
	even := amounts(b.allocate(max_items_limit + 1)!)
	assert even[0] == 2 && even[1] == 1 && even[max_items_limit - 1] == 1
}

fn test_capped_share_is_split_again() {
	assert split([2, 1, 2], [1, 10, 10], 4) == [1, 1, 2]
	// The first cap raises the other shares, which caps the second item too.
	assert split([4, 2, 1, 1], [1, 3, 10, 10], 10) == [1, 3, 3, 3]
	// A share of exactly desired fills the item, so the odd unit goes to another.
	assert split([3, 1, 2], [2, 10, 10], 4) == [2, 0, 2]
}

fn test_large_values_do_not_overflow() {
	mut b := new(Options{ max_items: max_items_limit })!
	for i in 0 .. max_items_limit {
		b.add(sp('i${i}', i % 3, max_units, 0, 10000, false))!
	}
	p := b.allocate(max_units)!
	assert p.total_desired == i64(max_units) * i64(max_items_limit)
	assert p.total_allocated == max_units
	check_conservation(p)
	mut over := false
	b.add(sp('over', 0, 1, 0, 1, false)) or { over = true }
	assert over && b.len() == max_items_limit
	assert b.allocate(max_units + 1) or { Plan{ budget: -1 } }.budget == -1
	assert b.allocate(-1) or { Plan{ budget: -1 } }.budget == -1
	// All items in one tier give the largest product, max_units times the weight sum.
	mut one := new(Options{ max_items: max_items_limit })!
	for i in 0 .. max_items_limit {
		one.add(sp('i${i}', 0, max_units, 0, 10000, false))!
	}
	assert amounts(one.allocate(max_units)!) == []int{len: max_items_limit, init: max_units / max_items_limit}
}

fn test_cow_isolation() {
	mut a := mk([sp('x', 1, 10, 0, 1, false), sp('y', 2, 20, 0, 1, false)])
	mut b := a
	b.add(sp('z', 3, 5, 0, 1, false))!
	assert a.len() == 2 && b.len() == 3
	a.add(sp('w', 3, 5, 0, 1, false))!
	assert b.item('w') == none
	assert a.item('z') == none
	mut c := b
	c.update(sp('x', 9, 99, 0, 4, true))!
	assert b.item('x')?.desired == 10 && c.item('x')?.desired == 99
	mut d := c
	removed_x := d.remove('x')!
	assert removed_x
	assert c.len() == 3 && d.len() == 2
	assert c.item('x') != none
	mut e := c
	cleared := e.clear()!
	assert cleared == 3
	assert c.len() == 3 && e.len() == 0
	mut xs := a.items()
	xs[0] = Item{
		id: 'evil'
	}
	assert a.item('evil') == none && a.items()[0].id == 'x'
	// Copies of a list with spare capacity must not share the next slot.
	mut grown := new(Options{})!
	for n in 0 .. 9 {
		mut p := grown
		mut q := grown
		p.add(sp('p', 0, 1, 0, 1, false))!
		q.add(sp('q', 0, 2, 0, 1, false))!
		assert p.item('q') == none && q.item('p') == none
		assert p.items().last().desired == 1 && q.items().last().desired == 2
		assert grown.len() == n && p.len() == n + 1
		grown.add(sp('g${n}', 0, 1, 0, 1, false))!
	}
	// Failed mutations are atomic.
	before := a.items()
	a.add(sp('x', 1, 1, 0, 1, false)) or {}
	a.update(sp('nope', 1, 1, 0, 1, false)) or {}
	a.update(sp('x', 1, 1, 2, 1, false)) or {}
	assert a.items() == before
	removed_missing := a.remove('missing')!
	assert !removed_missing
	// A malformed id is an error for remove and none for item.
	for id in ['', 'x y', 'x\n', 'x'.repeat(max_id_bytes + 1), raw([u8(0x78), 0xC3])] {
		mut msg := ''
		removed := a.remove(id) or {
			msg = err.msg()
			false
		}
		assert !removed && msg == 'tokenbudget: invalid id'
		assert a.item(id) == none
	}
	assert a.items() == before
	// update keeps the insertion position.
	a.update(sp('x', 1, 11, 0, 1, false))!
	assert a.items()[0].id == 'x' && a.items()[0].desired == 11
	assert a.item('missing') == none
}

// uninitialized_errors counts the calls that name the missing initialization.
fn uninitialized_errors(mut b Budget) int {
	mut msgs := []string{}
	b.add(sp('x', 1, 1, 0, 1, false)) or { msgs << err.msg() }
	b.update(sp('x', 1, 1, 0, 1, false)) or { msgs << err.msg() }
	b.remove('x') or { msgs << err.msg() }
	b.clear() or { msgs << err.msg() }
	b.allocate(1) or { msgs << err.msg() }
	return msgs.filter(it == 'tokenbudget: budget is not initialized').len
}

fn test_zero_value_fail_closed() {
	mut z := Budget{}
	assert z.len() == 0 && z.items().len == 0 && z.item('x') == none
	z_errors := uninitialized_errors(mut z)
	assert z_errors == 5
	assert z.len() == 0
	// Hand-built state fails closed on each guard alone.
	for h in [Budget{
		max_items: 3
	}, Budget{
		initialized: true
	}, Budget{
		initialized: true
		max_items:   max_items_limit + 1
	}] {
		assert h.allocate(1) or { Plan{ budget: -1 } }.budget == -1
		assert h.items().len == 0
	}
	ok := Budget{
		initialized: true
		max_items:   max_items_limit
	}
	assert ok.allocate(1)!.budget == 1
}

fn test_json_decode_fails_closed() {
	mut d := json2.decode[Budget]('{"initialized":true,"max_items":5,"list":[{"id":"x"}]}')!
	assert d.len() == 0 && d.item('x') == none
	d_errors := uninitialized_errors(mut d)
	assert d_errors == 5
	assert d.len() == 0
	mut e := json2.decode[Budget]('{}')!
	e_errors := uninitialized_errors(mut e)
	assert e_errors == 5
}

fn test_options_and_limits() {
	assert new(Options{ max_items: 0 }) or { Budget{} }.len() == 0
	mut bad := 0
	for n in [0, -1, max_items_limit + 1] {
		x := new(Options{ max_items: n }) or {
			bad++
			Budget{}
		}
		assert !x.initialized
	}
	assert bad == 3
	mut b := new(Options{ max_items: 2 })!
	b.add(sp('a', 0, 1, 0, 1, false))!
	b.add(sp('b', 0, 1, 0, 1, false))!
	mut full := false
	b.add(sp('c', 0, 1, 0, 1, false)) or { full = true }
	assert full
	removed_a := b.remove('a')!
	assert removed_a
	b.add(sp('c', 0, 1, 0, 1, false))!
	assert b.items()[0].id == 'b' && b.items()[1].id == 'c'
	assert new(Options{})!.max_items == default_max_items
	assert new(Options{ max_items: max_items_limit })!.initialized
}

fn test_spec_validation() {
	mut b := new(Options{})!
	bad := [sp('a', 0, -1, 0, 1, false), sp('a', 0, max_units + 1, 0, 1, false),
		sp('a', 0, 5, -1, 1, false), sp('a', 0, 5, 6, 1, false), sp('a', 0, 5, 0, 0, false),
		sp('a', 0, 5, 0, 10001, false), sp('a', 0, 5, 0, -3, false)]
	for s in bad {
		mut failed := false
		b.add(s) or { failed = true }
		assert failed
	}
	b.add(sp('a', 0, max_units, max_units, 10000, false))!
	assert b.len() == 1
	assert ItemSpec{}.weight == 1
}

fn test_id_validation() {
	good := ['a', 'agent/ctx-1', 'caf${cp_str(0xE9)}', cp_str(0x65E5) + cp_str(0x672C),
		cp_str(0x1F600), cp_str(0x10FFFF), cp_str(0xD7FF), cp_str(0xE000), cp_str(0xFFFF),
		'a'.repeat(max_id_bytes), cp_str(0x200B)]
	for id in good {
		assert valid_id(id), id
	}
	// Accepted code points next to each refused range.
	for cp in [0x21, 0x7E, 0xA1, 0x061B, 0x061D, 0x167F, 0x1681, 0x1FFF, 0x200B, 0x200D, 0x2010,
		0x2027, 0x2030, 0x205E, 0x2060, 0x2065, 0x206A, 0x2FFF, 0x3001] {
		assert valid_id(cp_str(cp)), cp.hex()
	}
	assert !valid_id('')
	assert !valid_id('a'.repeat(max_id_bytes + 1))
	assert !valid_id(cp_str(0x20AC).repeat(43))
	for cp in 0 .. 0x21 {
		assert !valid_id('a${cp_str(cp)}b')
	}
	for cp in 0x7F .. 0xA1 {
		assert !valid_id('a${cp_str(cp)}b')
	}
	bidi := [0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068,
		0x2069]
	assert bidi.len == 12
	for cp in bidi {
		assert !valid_id('a${cp_str(cp)}'), cp.hex()
	}
	mut spaces := [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F,
		0x205F, 0x3000]
	for cp in 0x2000 .. 0x200B {
		spaces << cp
	}
	assert spaces.len == 25
	for cp in spaces {
		assert !valid_id('${cp_str(cp)}a'), cp.hex()
	}
	broken := [[u8(0x61), 0x80], [u8(0xC3), 0xC3], [u8(0xC0), 0x80], [u8(0xC1), 0xBF],
		[u8(0xE0), 0x80, 0x80], [u8(0xE0), 0x9F, 0xBF], [u8(0xF0), 0x80, 0x80, 0x80],
		[u8(0xF0), 0x8F, 0xBF, 0xBF], [u8(0xED), 0xA0, 0x80], [u8(0xED), 0xBF, 0xBF],
		[u8(0xF4), 0x90, 0x80, 0x80], [u8(0xF5), 0x80, 0x80, 0x80], [u8(0xFF)], [u8(0xE2), 0x82],
		[u8(0xF0), 0x9F, 0x98], [u8(0xC3)], [u8(0xC3), 0x28], [u8(0xE2), 0x28, 0xA1], [u8(0xF8),
			0x88, 0x80, 0x80, 0x80]]
	for bytes in broken {
		assert !valid_id(raw(bytes)), bytes.str()
		assert !valid_id('ok${raw(bytes)}')
	}
	mut b := new(Options{})!
	b.add(sp('zq9${cp_str(0x202E)}xk7', 0, 1, 0, 1, false)) or {
		assert !err.msg().contains('zq9')
		assert !err.msg().contains('xk7')
	}
	b.add(sp('qzx', 0, 1, 0, 1, false))!
	b.add(sp('qzx', 0, 1, 0, 1, false)) or { assert !err.msg().contains('qzx') }
}

fn test_enum_guard() {
	assert int(FitStatus.evicted) == 0
	assert int(FitStatus.pinned_shortfall) == 3
	assert Allocation{}.status == .evicted
	bad := [42]
	s := unsafe { FitStatus(bad[0]) }
	assert s != .evicted && s != .partial && s != .full && s != .pinned_shortfall
}

fn test_readme_example() {
	mut b := new(Options{})!
	b.add(ItemSpec{ id: 'system', priority: 9, desired: 800, pinned: true })!
	b.add(ItemSpec{ id: 'history', priority: 5, desired: 6000, min_units: 500, weight: 3 })!
	b.add(ItemSpec{ id: 'docs', priority: 5, desired: 4000 })!
	plan := b.allocate(6800)!
	mut lines := []string{}
	for a in plan.allocations {
		lines << '${a.id}: ${a.allocated}/${a.desired} ${a.status}'
	}
	assert lines == ['system: 800/800 full', 'history: 4625/6000 partial', 'docs: 1375/4000 partial']
	assert plan.unallocated == 0
}

struct Rng {
mut:
	s u64
}

fn (mut r Rng) below(n int) int {
	r.s = r.s * 6364136223846793005 + 1442695040888963407
	return int((r.s >> 33) % u64(n))
}

// reference_split is a second weighted split, by fill level: it caps items one by
// one in order of room per weight, then picks the heaviest item for each odd unit.
fn reference_split(specs []ItemSpec, admitted []int, mut want []int, budget int) int {
	mut left := i64(budget)
	mut open := admitted.filter(specs[it].desired > specs[it].min_units)
	mut weights := i64(0)
	for i in open {
		weights += specs[i].weight
	}
	for open.len > 0 {
		mut low := 0
		for k in 1 .. open.len {
			a := specs[open[k]]
			z := specs[open[low]]
			if i64(a.desired - a.min_units) * z.weight < i64(z.desired - z.min_units) * a.weight {
				low = k
			}
		}
		s := specs[open[low]]
		if i64(s.desired - s.min_units) * weights > left * s.weight {
			break
		}
		want[open[low]] = s.desired
		left -= s.desired - s.min_units
		weights -= s.weight
		open.delete(low)
	}
	if open.len == 0 {
		return int(left)
	}
	mut odd := left
	for i in open {
		share := left * specs[i].weight / weights
		want[i] += int(share)
		odd -= share
	}
	for odd > 0 {
		mut top := 0
		for k in 1 .. open.len {
			if specs[open[k]].weight > specs[open[top]].weight {
				top = k
			}
		}
		want[open[top]]++
		open.delete(top)
		odd--
	}
	return 0
}

fn test_random_oracle() {
	mut r := Rng{
		s: 20260101
	}
	for _ in 0 .. 5000 {
		count := r.below(9)
		no_mins := r.below(2) == 0
		mut specs := []ItemSpec{}
		for i in 0 .. count {
			desired := if r.below(8) == 0 { r.below(5) } else { r.below(40) }
			min_units := if no_mins || r.below(2) == 0 { 0 } else { r.below(desired + 1) }
			weight := if r.below(6) == 0 { 10000 } else { 1 + r.below(5) }
			specs << sp('i${i}', r.below(4), desired, min_units, weight, r.below(5) == 0)
		}
		b := mk(specs)
		budget := r.below(120)
		p := b.allocate(budget)!
		p2 := b.allocate(budget)!
		assert p2 == p
		check_conservation(p)
		assert p.allocations.len == count
		mut left := budget
		mut order := []int{}
		for i in 0 .. count {
			order << i
		}
		for i in 1 .. count {
			mut j := i
			for j > 0 && specs[order[j - 1]].priority < specs[order[j]].priority {
				order[j - 1], order[j] = order[j], order[j - 1]
				j--
			}
		}
		for i in order {
			if specs[i].pinned {
				want := if left < specs[i].desired { left } else { specs[i].desired }
				assert p.allocations[i].allocated == want
				left -= want
			}
		}
		// Each unpinned tier against the second split, after the same admission rule.
		for priority in [3, 2, 1, 0] {
			mut want := []int{len: count}
			mut admitted := []int{}
			for i, s in specs {
				if !s.pinned && s.priority == priority && s.min_units <= left {
					want[i] = s.min_units
					left -= s.min_units
					admitted << i
				}
			}
			left = reference_split(specs, admitted, mut want, left)
			for i, s in specs {
				if !s.pinned && s.priority == priority {
					assert p.allocations[i].allocated == want[i]
				}
			}
		}
		assert p.unallocated == left
		more := b.allocate(budget + r.below(30))!
		for i, a in p.allocations {
			assert a.id == specs[i].id
			assert a.status != .pinned_shortfall || a.pinned
			if a.pinned {
				assert more.allocations[i].allocated >= a.allocated
				continue
			}
			assert a.allocated == 0 || a.allocated >= a.min_units
			if p.unallocated > 0 {
				assert a.allocated == a.desired || (a.allocated == 0 && a.min_units > p.unallocated)
			}
			for o in p.allocations {
				if !o.pinned && o.allocated > 0 && o.priority < a.priority {
					assert a.allocated == a.desired || (a.allocated == 0 && a.min_units > 0)
				}
			}
		}
		if p.pinned_shortfall {
			assert p.unallocated == 0
		}
		if no_mins {
			mut want := i64(0)
			for a in p.allocations {
				want += i64(a.desired)
			}
			assert p.total_allocated == if i64(budget) < want { budget } else { int(want) }
			assert more.total_allocated >= p.total_allocated
		}
	}
}
