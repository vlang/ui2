// Module recurrence expands repeating date rules into their dates, for calendars, reminders and
// billing. It computes in integers on the proleptic Gregorian calendar and reads no clock.
module recurrence

pub const min_year = 1
pub const max_year = 9999
pub const max_interval = 1000 // Upper limit of Rule.interval.
pub const max_count = 100_000 // Upper limit of Rule.count.
pub const max_exdates = 256 // Excluded dates one schedule holds at most.
pub const max_expand_results = 4096 // Upper limit of the limit passed to expand.

// Bits of Rule.weekdays.
pub const mask_mon = u8(1 << 0)
pub const mask_tue = u8(1 << 1)
pub const mask_wed = u8(1 << 2)
pub const mask_thu = u8(1 << 3)
pub const mask_fri = u8(1 << 4)
pub const mask_sat = u8(1 << 5)
pub const mask_sun = u8(1 << 6)
pub const mask_all_days = u8(0x7f)
pub const mask_weekdays = u8(0x1f)
pub const mask_weekend = u8(0x60)

const month_lengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]!
const weekday_order = [Weekday.mon, .tue, .wed, .thu, .fri, .sat, .sun]!
// Serials count days from 0000-03-01, a Wednesday, so every date from year 1 has a positive one.
const last_serial = 3_652_364 // 9999-12-31
const zero_date = Date{}

// Date is a day without a time or time zone. new_schedule and every query refuse invalid ones.
pub struct Date {
pub:
	year  int // 1 to 9999
	month int // 1 to 12
	day   int // 1 to the number of days in the month
}

// Weekday is a day of the week, Monday first.
pub enum Weekday {
	mon
	tue
	wed
	thu
	fri
	sat
	sun
}

// Frequency picks how a rule repeats. Each value uses its own fields of Rule and no others.
pub enum Frequency {
	daily               // every interval days
	weekly              // the weekdays bits, every interval weeks
	monthly_day         // month_day, every interval months
	monthly_nth_weekday // the nth weekday, every interval months
	yearly_day          // month and month_day, every interval years
	yearly_nth_weekday  // the nth weekday of month, every interval years
}

// MonthEndPolicy decides what month_day does in a month that is too short for it.
pub enum MonthEndPolicy {
	skip  // no date that month, as RFC 5545 does
	clamp // the last day of that month
}

// Rule describes a schedule. A field its frequency does not use must keep its zero or default
// value, so new_schedule refuses an option it would otherwise ignore.
pub struct Rule {
pub:
	start      Date // The first possible date, a date of the schedule only if it fits the rule
	freq       Frequency
	interval   int = 1 // 1 to max_interval
	weekdays   u8 // .weekly: mask_* bits, at least one
	week_start Weekday = .mon // .weekly: the first day of a week
	month_day  int     // .monthly_day: 1 to 31; .yearly_day: 1 to month's length in a leap year
	nth        int     // .*_nth_weekday: 1 to 5, or -1 for the last
	weekday    Weekday // .*_nth_weekday
	month      int     // .yearly_*: 1 to 12
	month_end  MonthEndPolicy = .skip // .monthly_day and .yearly_day
	count      int    // 0, or how many dates the rule generates before exdates are removed
	has_until  bool   // Whether until is set.
	until      Date   // The last possible date. It must stay zero without has_until.
	exdates    []Date // Dates taken out of the schedule.
}

// NextDate is the answer of next_on_or_after.
pub struct NextDate {
pub:
	found bool
	date  Date
}

// Schedule holds a checked rule. Construct it with new_schedule: Schedule{} fails closed, and so
// does one decoded from JSON, which skips every field. Value copies are independent.
pub struct Schedule {
	initialized bool @[skip]
	rule        Rule @[skip] // Without its exdates, which are in excluded.
	first       int  @[skip] // Serial of the start.
mut:
	last     int    @[skip] // Serial of until, of the count-th date or of 9999-12-31.
	excluded []Date @[skip] // Sorted, no repeats. Value copies share it, so a change replaces it.
}

// date returns the date, or an error for a day that does not exist or a year outside 1 to 9999.
pub fn date(year int, month int, day int) !Date {
	need(Date{year, month, day}.is_valid(), 'not a valid date')!
	return Date{year, month, day}
}

// is_valid reports whether the date names a real day in the years 1 to 9999.
pub fn (d Date) is_valid() bool {
	return d.year >= min_year && d.year <= max_year && d.month >= 1 && d.month <= 12 && d.day >= 1
		&& d.day <= month_length(d.year, d.month)
}

// weekday is the day of the week of a valid date, and .mon for an invalid one.
pub fn (d Date) weekday() Weekday {
	if !d.is_valid() {
		return .mon
	}
	return weekday_order[day_of_week(serial_of(d))]
}

// new_schedule checks the rule, refusing any field out of range or unused by the frequency.
pub fn new_schedule(rule Rule) !Schedule {
	need(rule.start.is_valid(), 'start must be a valid date')!
	named := within(int(rule.freq), 0, 5) && within(int(rule.weekday), 0, 6)
		&& within(int(rule.week_start), 0, 6) && within(int(rule.month_end), 0, 1)
	need(named, 'freq, weekday, week_start and month_end must be named values')!
	need(within(rule.interval, 1, max_interval), 'interval must be 1 to 1000')!
	need(within(rule.count, 0, max_count), 'count must be 0 to 100000')!
	need(rule.count == 0 || !rule.has_until, 'count and until cannot both be set')!
	until_ok := rule.until.is_valid() && serial_of(rule.until) >= serial_of(rule.start)
	need(!rule.has_until || until_ok, 'until must be a valid date on or after start')!
	need(rule.has_until || rule.until == zero_date, 'until is set without has_until')!
	need(fits(rule), 'a field is out of range or not used by the frequency')!
	mut s := Schedule{
		initialized: true
		rule:        Rule{
			...rule
			exdates: []Date{}
		}
		first:       serial_of(rule.start)
		last:        if rule.has_until { serial_of(rule.until) } else { last_serial }
	}
	// count is reached before exdates are taken out, as RFC 5545 does with COUNT and EXDATE.
	mut at := s.next_generated(s.first)
	for i := 1; i < rule.count && at >= 0; i++ {
		at = s.next_generated(at + 1)
	}
	if rule.count > 0 && at >= 0 {
		s.last = at
	}
	for d in rule.exdates {
		need(s.add_exdate(d)!, 'an exdate is repeated')!
	}
	return s
}

// add_exdate takes a date out of the schedule. It returns false when the date is already out.
pub fn (mut s Schedule) add_exdate(d Date) !bool {
	s.check(d)!
	at, found := find_date(s.excluded, d)
	need(found || s.excluded.len < max_exdates, 'at most 256 exdates')!
	if !found {
		mut list := s.excluded.clone()
		list.insert(at, d)
		s.excluded = list
	}
	return !found
}

// remove_exdate puts an excluded date back. It returns false when the date was not excluded.
pub fn (mut s Schedule) remove_exdate(d Date) !bool {
	s.check(d)!
	at, found := find_date(s.excluded, d)
	if found {
		mut list := s.excluded.clone()
		list.delete(at)
		s.excluded = list
	}
	return found
}

// expand returns up to limit dates of the schedule from from through to, in ascending order.
pub fn (s &Schedule) expand(from Date, to Date, limit int) ![]Date {
	s.check(from)!
	s.check(to)!
	end := serial_of(to)
	need(end >= serial_of(from), 'to must not be before from')!
	need(within(limit, 1, max_expand_results), 'limit must be 1 to 4096')!
	mut out := []Date{}
	mut at := s.next_kept(serial_of(from))
	for at >= 0 && at <= end && out.len < limit {
		out << date_at(at)
		at = s.next_kept(at + 1)
	}
	return out
}

// next_on_or_after returns the first date of the schedule on or after from, if there is one.
pub fn (s &Schedule) next_on_or_after(from Date) !NextDate {
	s.check(from)!
	at := s.next_kept(serial_of(from))
	return if at < 0 { NextDate{} } else { NextDate{true, date_at(at)} }
}

// occurs_on reports whether d is a date of the schedule.
pub fn (s &Schedule) occurs_on(d Date) !bool {
	s.check(d)!
	return s.next_kept(serial_of(d)) == serial_of(d)
}

// is_initialized reports whether new_schedule built the schedule.
pub fn (s &Schedule) is_initialized() bool {
	return s.initialized
}

// exdates returns a copy of the excluded dates in ascending order.
pub fn (s &Schedule) exdates() []Date {
	return s.excluded.clone()
}

fn (s &Schedule) check(d Date) ! {
	need(s.initialized, 'construct the schedule with new_schedule')!
	need(d.is_valid(), 'not a valid date')!
}

// next_kept is like next_generated but passes over excluded dates.
fn (s &Schedule) next_kept(from int) int {
	mut at := s.next_generated(from)
	for at >= 0 && date_at(at) in s.excluded {
		at = s.next_generated(at + 1)
	}
	return at
}

// next_generated is the first serial from from to the last date that the rule generates, or -1. It
// computes the period of from, so a date far from the start needs no walk through those between.
fn (s &Schedule) next_generated(from int) int {
	x := if from < s.first { s.first } else { from }
	if x > s.last {
		return -1
	}
	r := s.rule
	n := r.interval
	mut at := -1
	match r.freq {
		.daily {
			at = x + (n - (x - s.first) % n) % n
		}
		.weekly {
			week0 := s.first - (day_of_week(s.first) - int(r.week_start) + 7) % 7
			at = x
			// A week outside the interval is skipped whole, and a day of a kept week is checked.
			for at <= s.last && ((at - week0) / 7 % n != 0 || r.weekdays & u8(1 << day_of_week(at)) == 0) {
				week := (at - week0) / 7
				at = if week % n != 0 { week0 + (week + n - week % n) * 7 } else { at + 1 }
			}
		}
		else {
			yearly := r.freq in [.yearly_day, .yearly_nth_weekday]
			step := if yearly { 12 * n } else { n }
			base := r.start.year * 12 + (if yearly { r.month } else { r.start.month }) - 1
			d := date_at(x)
			mut k := d.year * 12 + d.month - 1 - base
			k = if k <= 0 { 0 } else { k + (step - k % step) % step }
			for idx := base + k; at < 0 && idx < (max_year + 1) * 12; idx += step {
				candidate := s.in_month(idx / 12, idx % 12 + 1)
				if candidate >= x {
					at = candidate
				}
			}
		}
	}
	return if at > s.last { -1 } else { at }
}

// in_month is the serial of the rule's date in a month, or -1. Only nth weekday rules have an nth.
fn (s &Schedule) in_month(year int, month int) int {
	r := s.rule
	length := month_length(year, month)
	first := day_of_week(serial_of(Date{year, month, 1}))
	mut day := r.month_day
	if r.nth > 0 {
		day = 1 + (int(r.weekday) - first + 7) % 7 + 7 * (r.nth - 1)
	} else if r.nth < 0 {
		day = length - (first + length - 1 - int(r.weekday)) % 7
	} else if day > length && r.month_end == .clamp {
		day = length
	}
	return if day > length { -1 } else { serial_of(Date{year, month, day}) }
}

// fits reports whether every field the frequency uses is in range and every other one is unset.
fn fits(r Rule) bool {
	weekly := r.freq == .weekly
	by_day := r.freq in [.monthly_day, .yearly_day]
	by_nth := r.freq in [.monthly_nth_weekday, .yearly_nth_weekday]
	yearly := r.freq in [.yearly_day, .yearly_nth_weekday]
	// The month is checked first, and 2000 is a leap year, so that February 29 is a yearly date.
	return (r.weekdays != 0) == weekly && r.weekdays <= mask_all_days
		&& (weekly || r.week_start == .mon) && (r.nth != 0) == by_nth && within(r.nth, -1, 5)
		&& (by_nth || r.weekday == .mon) && (r.month != 0) == yearly && within(r.month, 0, 12)
		&& (r.month_day != 0) == by_day && within(r.month_day, 0, 31)
		&& (!yearly || r.month_day <= month_length(2000, r.month)) && (by_day || r.month_end == .skip)
}

fn within(value int, low int, high int) bool {
	return value >= low && value <= high
}

fn need(ok bool, msg string) ! {
	if !ok {
		return error('recurrence: ' + msg)
	}
}

// find_date returns where d is in a sorted list, or where it would go, and whether it is there.
fn find_date(list []Date, d Date) (int, bool) {
	key := serial_of(d)
	for i, item in list {
		if serial_of(item) >= key {
			return i, item == d
		}
	}
	return list.len, false
}

fn month_length(year int, month int) int {
	leap := year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
	return if month == 2 && leap { 29 } else { month_lengths[month - 1] }
}

// day_of_week is 0 for Monday through 6 for Sunday.
fn day_of_week(serial int) int {
	return (serial + 2) % 7
}

// serial_of is days_from_civil from Howard Hinnant's public-domain algorithms. From the year 1 on
// every value is positive, so division needs no floor correction.
fn serial_of(d Date) int {
	y := if d.month <= 2 { d.year - 1 } else { d.year }
	era := y / 400
	yoe := y - era * 400
	doy := (153 * ((d.month + 9) % 12) + 2) / 5 + d.day - 1
	return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy
}

// date_at is the inverse of serial_of, after civil_from_days.
fn date_at(serial int) Date {
	era := serial / 146_097
	doe := serial - era * 146_097
	yoe := (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
	doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
	mp := (5 * doy + 2) / 153
	month := if mp < 10 { mp + 3 } else { mp - 9 }
	year := yoe + era * 400 + if month <= 2 { 1 } else { 0 }
	return Date{year, month, doy - (153 * mp + 2) / 5 + 1}
}
