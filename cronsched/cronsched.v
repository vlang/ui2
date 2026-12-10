module cronsched

// Deterministic 5-field cron schedule parser and minute-grid iterator for
// proleptic Gregorian years 1..9999. Schedules are immutable bitmask values.

pub const max_expr_bytes = 256
pub const max_results_limit = 4096

const days_in_months = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]!
const month_names = 'janfebmaraprmayjunjulaugsepoctnovdec'
const dow_names = 'sunmontuewedthufrisat'

// DateTime is a minute-resolution civil date-time without a time zone.
pub struct DateTime {
pub:
	year   int
	month  int
	day    int
	hour   int
	minute int
}

// Schedule is a parsed cron expression. Every field is skipped by decoders so
// a zero or JSON-decoded value stays uninitialized and fails closed.
pub struct Schedule {
	min_mask    u64  @[skip]
	hour_mask   u32  @[skip]
	dom_mask    u32  @[skip]
	month_mask  u16  @[skip]
	dow_mask    u8   @[skip]
	dom_star    bool @[skip]
	dow_star    bool @[skip]
	initialized bool @[skip]
}

fn month_days(y int, m int) int {
	if m == 2 && y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) {
		return 29
	}
	return days_in_months[m - 1]
}

// is_valid_datetime reports whether dt is a real date in years 1..9999.
pub fn is_valid_datetime(dt DateTime) bool {
	return dt.year >= 1 && dt.year <= 9999 && dt.month >= 1 && dt.month <= 12 && dt.day >= 1
		&& dt.day <= month_days(dt.year, dt.month) && dt.hour >= 0 && dt.hour <= 23
		&& dt.minute >= 0 && dt.minute <= 59
}

// weekday returns 0=Sunday..6=Saturday using a March-based day count.
fn weekday(y int, m int, d int) int {
	p := if m <= 2 { y - 1 } else { y }
	return (p * 365 + p / 4 - p / 100 + p / 400 + (153 * ((m + 9) % 12) + 2) / 5 + d + 2) % 7
}

fn key(dt DateTime) i64 {
	return ((i64(dt.year) * 100 + i64(dt.month)) * 100 + i64(dt.day)) * 10000 +
		i64(dt.hour) * 100 + i64(dt.minute)
}

// valid_text enforces strict RFC 3629 UTF-8 and rejects controls (except the
// tab separator), C1, bidi controls, and every non-ASCII white space.
fn valid_text(s string) bool {
	mut i := 0
	for i < s.len {
		c := s[i]
		n := if c >= 0xf0 {
			3
		} else if c >= 0xe0 {
			2
		} else if c >= 0xc0 {
			1
		} else {
			0
		}
		if (c >= 0x80 && c < 0xc2) || c > 0xf4 || n >= s.len - i {
			return false
		}
		mut cp := int(c) & (0x7f >> n)
		for k in 1 .. n + 1 {
			if s[i + k] & 0xc0 != 0x80 {
				return false
			}
			cp = cp * 64 + int(s[i + k] & 0x3f)
		}
		if (n == 2 && cp < 0x800) || (n == 3 && cp < 0x10000) || cp > 0x10ffff
			|| (cp >= 0xd800 && cp <= 0xdfff) || bad_codepoint(cp) {
			return false
		}
		i += n + 1
	}
	return true
}

fn bad_codepoint(cp int) bool {
	return (cp < 0x20 && cp != 0x09) || (cp >= 0x7f && cp <= 0xa0) || cp == 0x061c || cp == 0x1680
		|| (cp >= 0x2000 && cp <= 0x200a) || cp == 0x200e || cp == 0x200f
		|| (cp >= 0x2028 && cp <= 0x202f) || cp == 0x205f || (cp >= 0x2066 && cp <= 0x2069)
		|| cp == 0x3000
}

fn ascii_lower(s string) string {
	mut b := []u8{cap: s.len}
	for c in s {
		b << if c >= `A` && c <= `Z` { c + 32 } else { c }
	}
	return b.bytestr()
}

// parse_value kind: 0 numeric, 1 month (names allowed), 2 weekday (names allowed).
fn parse_value(t string, kind int) !int {
	if t.len == 3 && kind != 0 {
		pos := (if kind == 1 { month_names } else { dow_names }).index(ascii_lower(t)) or { -1 }
		if pos >= 0 && pos % 3 == 0 {
			return pos / 3 + kind % 2
		}
	}
	if t == '' || t.len > 2 {
		return error('cron: invalid value')
	}
	mut v := 0
	for c in t {
		if c < `0` || c > `9` {
			return error('cron: invalid value')
		}
		v = v * 10 + int(c - `0`)
	}
	return v
}

// parse_field returns the value mask and whether the raw field was exactly '*'.
// N/step is rejected because dialects disagree on whether it means N..max.
fn parse_field(f string, lo int, hi int, kind int) !(u64, bool) {
	vmax := if kind == 2 { 7 } else { hi }
	mut mask := u64(0)
	for item in f.split(',') {
		parts := item.split('/')
		if parts.len > 2 {
			return error('cron: malformed item')
		}
		mut a, mut b := lo, hi
		if parts[0] != '*' {
			r := parts[0].split('-')
			if r.len > 2 || (r.len == 1 && parts.len == 2) {
				return error('cron: malformed item or N/step (use a-b/step)')
			}
			a = parse_value(r[0], kind)!
			b = if r.len == 2 { parse_value(r[1], kind)! } else { a }
		}
		step := if parts.len == 2 { parse_value(parts[1], 0)! } else { 1 }
		if step < 1 || a < lo || b > vmax || a > b {
			return error('cron: value out of range')
		}
		mut v := a
		for v <= b {
			pos := if kind == 2 && v == 7 { 0 } else { v }
			mask |= u64(1) << u64(pos)
			v += step
		}
	}
	return mask, f == '*'
}

// parse compiles a 5-field cron expression or a classic @nickname.
pub fn parse(expr string) !Schedule {
	if expr == '' || expr.len > max_expr_bytes || !valid_text(expr) || expr.trim(' \t') != expr {
		return error('cron: invalid expression')
	}
	if expr[0] == `@` {
		x := match ascii_lower(expr) {
			'@yearly', '@annually' { '0 0 1 1 *' }
			'@monthly' { '0 0 1 * *' }
			'@weekly' { '0 0 * * 0' }
			'@daily' { '0 0 * * *' }
			'@hourly' { '0 * * * *' }
			else { return error('cron: unknown nickname') }
		}
		return parse(x)
	}
	f := expr.replace('\t', ' ').split(' ').filter(it != '')
	if f.len != 5 {
		return error('cron: expected exactly 5 fields')
	}
	mi, _ := parse_field(f[0], 0, 59, 0)!
	hr, _ := parse_field(f[1], 0, 23, 0)!
	dm, dstar := parse_field(f[2], 1, 31, 0)!
	mo, _ := parse_field(f[3], 1, 12, 1)!
	dw, wstar := parse_field(f[4], 0, 6, 2)!
	return Schedule{
		min_mask:    mi
		hour_mask:   u32(hr)
		dom_mask:    u32(dm)
		month_mask:  u16(mo)
		dow_mask:    u8(dw)
		dom_star:    dstar
		dow_star:    wstar
		initialized: true
	}
}

fn (s &Schedule) check(dt DateTime) ! {
	if !s.initialized || !is_valid_datetime(dt) {
		return error('cron: uninitialized schedule or invalid date-time')
	}
}

fn bit(mask u64, i int) bool {
	return mask & (u64(1) << u64(i)) != 0
}

// day_ok applies the day rule: when both day fields are restricted a date
// matches if either does; otherwise both must (a '*' side always matches).
fn (s &Schedule) day_ok(y int, m int, d int) bool {
	by_dom := bit(u64(s.dom_mask), d)
	by_dow := bit(u64(s.dow_mask), weekday(y, m, d))
	if !s.dom_star && !s.dow_star {
		return by_dom || by_dow
	}
	return by_dom && by_dow
}

// scan finds the first set bit from `from` toward `to`; dir is +1 or -1.
fn scan(mask u64, from int, to int, dir int) int {
	mut i := from
	for (to - i) * dir >= 0 {
		if bit(mask, i) {
			return i
		}
		i += dir
	}
	return -1
}

fn (s &Schedule) day_mask(y int, m int) u64 {
	mut r := u64(0)
	for x in 1 .. month_days(y, m) + 1 {
		if s.day_ok(y, m, x) {
			r |= u64(1) << u64(x)
		}
	}
	return r
}

// edge picks the first (dir > 0) or last value of a unit.
fn edge(dir int, first int, last int) int {
	return if dir > 0 { first } else { last }
}

// find returns the nearest match at or beyond the position in direction dir.
// A unit with no candidate carries into the next larger one and resets the
// smaller ones to their edge, so cost is bounded by years, not minutes. Inputs
// may overshoot by one (minute 60, hour 24, day 32) or undershoot (minute -1).
fn (s &Schedule) find(dir int, dt DateTime) ?DateTime {
	mut y, mut mo, mut d, mut h, mut mi := dt.year, dt.month, dt.day, dt.hour, dt.minute + dir
	for y >= 1 && y <= 9999 {
		m := scan(u64(s.month_mask), mo, edge(dir, 12, 1), dir)
		if m < 0 {
			y += dir
			mo, d, h, mi = edge(dir, 1, 12), edge(dir, 1, 31), edge(dir, 0, 23), edge(dir, 0, 59)
			continue
		}
		if m != mo {
			mo, d, h, mi = m, edge(dir, 1, 31), edge(dir, 0, 23), edge(dir, 0, 59)
		}
		dn := scan(s.day_mask(y, mo), d, edge(dir, 31, 1), dir)
		if dn < 0 {
			mo, d, h, mi = mo + dir, edge(dir, 1, 31), edge(dir, 0, 23), edge(dir, 0, 59)
			if mo < 1 || mo > 12 {
				mo = edge(dir, 1, 12)
				y += dir
			}
			continue
		}
		if dn != d {
			d, h, mi = dn, edge(dir, 0, 23), edge(dir, 0, 59)
		}
		hn := scan(u64(s.hour_mask), h, edge(dir, 23, 0), dir)
		if hn < 0 {
			d, h, mi = d + dir, edge(dir, 0, 23), edge(dir, 0, 59)
			continue
		}
		if hn != h {
			h, mi = hn, edge(dir, 0, 59)
		}
		mn := scan(s.min_mask, mi, edge(dir, 59, 0), dir)
		if mn < 0 {
			h, mi = h + dir, edge(dir, 0, 59)
			if h < 0 || h > 23 {
				d, h = d + dir, edge(dir, 0, 23)
			}
			continue
		}
		return DateTime{y, mo, d, h, mn}
	}
	return none
}

// matches reports whether dt is a firing minute of the schedule.
pub fn (s &Schedule) matches(dt DateTime) !bool {
	s.check(dt)!
	return bit(u64(s.month_mask), dt.month) && bit(u64(s.hour_mask), dt.hour)
		&& bit(s.min_mask, dt.minute) && s.day_ok(dt.year, dt.month, dt.day)
}

// next_after returns the first match strictly after dt, or an error if none by 9999-12-31.
pub fn (s &Schedule) next_after(dt DateTime) !DateTime {
	s.check(dt)!
	return s.find(1, dt) or { error('cron: no later match') }
}

// prev_before returns the last match strictly before dt, or an error if none since 0001-01-01.
pub fn (s &Schedule) prev_before(dt DateTime) !DateTime {
	s.check(dt)!
	return s.find(-1, dt) or { error('cron: no earlier match') }
}

// next_n returns up to count matches strictly after dt, in ascending order.
pub fn (s &Schedule) next_n(dt DateTime, count int) ![]DateTime {
	s.check(dt)!
	if count < 0 || count > max_results_limit {
		return error('cron: count out of range')
	}
	mut out := []DateTime{cap: count}
	mut cur := dt
	for out.len < count {
		cur = s.next_after(cur) or { break }
		out << cur
	}
	return out
}

// between returns up to limit matches in the inclusive range [start, end].
pub fn (s &Schedule) between(start DateTime, end DateTime, limit int) ![]DateTime {
	s.check(start)!
	if !is_valid_datetime(end) || key(start) > key(end) {
		return error('cron: invalid range')
	}
	if limit < 0 || limit > max_results_limit {
		return error('cron: limit out of range')
	}
	mut out := []DateTime{cap: limit}
	if limit > 0 && s.matches(start)! {
		out << start
	}
	mut cur := start
	for out.len < limit {
		n := s.next_after(cur) or { break }
		if key(n) > key(end) {
			break
		}
		out << n
		cur = n
	}
	return out
}
