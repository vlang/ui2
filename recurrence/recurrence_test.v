module recurrence

import x.json2

const not_built = 'recurrence: construct the schedule with new_schedule'
const bad_date = 'recurrence: not a valid date'
const bad_start = 'recurrence: start must be a valid date'
const unnamed = 'recurrence: freq, weekday, week_start and month_end must be named values'
const bad_interval = 'recurrence: interval must be 1 to 1000'
const bad_count = 'recurrence: count must be 0 to 100000'
const count_and_until = 'recurrence: count and until cannot both be set'
const bad_until = 'recurrence: until must be a valid date on or after start'
const stray_until = 'recurrence: until is set without has_until'
const bad_fields = 'recurrence: a field is out of range or not used by the frequency'
const too_many = 'recurrence: at most 256 exdates'
const repeated = 'recurrence: an exdate is repeated'
const bad_range = 'recurrence: to must not be before from'
const bad_limit = 'recurrence: limit must be 1 to 4096'
const last_date = Date{9999, 12, 31}
const sakamoto_offsets = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]!
const all_freqs = [Frequency.daily, .weekly, .monthly_day, .monthly_nth_weekday, .yearly_day,
	.yearly_nth_weekday]!
const start_years = [1, 2, 1899, 1900, 1999, 2000, 2023, 2024, 2099, 2100, 9990]!
const intervals = [1, 1, 2, 3, 5, 13]!
const nth_choices = [-1, 1, 2, 3, 4, 5]!

struct Refusal {
	rule Rule
	msg  string
}

struct Lcg {
mut:
	state u64
}

fn (mut g Lcg) below(n int) int {
	g.state = g.state * u64(6364136223846793005) + u64(1442695040888963407)
	return int((g.state >> 33) % u64(n))
}

fn ymd(year int, month int, day int) Date {
	return date(year, month, day) or { panic(err.msg()) }
}

fn sched(rule Rule) Schedule {
	return new_schedule(rule) or { panic(err.msg()) }
}

fn dates(s Schedule, from Date, to Date) []Date {
	return s.expand(from, to, max_expand_results) or { panic(err.msg()) }
}

fn occurs(s Schedule, d Date) bool {
	return s.occurs_on(d) or { panic(err.msg()) }
}

fn next_of(s Schedule, d Date) NextDate {
	return s.next_on_or_after(d) or { panic(err.msg()) }
}

fn add(mut s Schedule, d Date) bool {
	return s.add_exdate(d) or { panic(err.msg()) }
}

fn remove(mut s Schedule, d Date) bool {
	return s.remove_exdate(d) or { panic(err.msg()) }
}

fn rule_err(rule Rule) string {
	new_schedule(rule) or { return err.msg() }
	return ''
}

fn date_err(year int, month int, day int) string {
	date(year, month, day) or { return err.msg() }
	return ''
}

fn add_err(mut s Schedule, d Date) string {
	s.add_exdate(d) or { return err.msg() }
	return ''
}

fn remove_err(mut s Schedule, d Date) string {
	s.remove_exdate(d) or { return err.msg() }
	return ''
}

fn expand_err(s Schedule, from Date, to Date, limit int) string {
	s.expand(from, to, limit) or { return err.msg() }
	return ''
}

fn next_err(s Schedule, d Date) string {
	s.next_on_or_after(d) or { return err.msg() }
	return ''
}

fn occurs_err(s Schedule, d Date) string {
	s.occurs_on(d) or { return err.msg() }
	return ''
}

// The test keeps its own calendar arithmetic, apart from serial_of and date_at, to check them.
fn oracle_month_length(year int, month int) int {
	if month == 2 {
		return if year % 400 == 0 || (year % 4 == 0 && year % 100 != 0) { 29 } else { 28 }
	}
	return if month in [4, 6, 9, 11] { 30 } else { 31 }
}

fn next_day(d Date) Date {
	if d.day < oracle_month_length(d.year, d.month) {
		return Date{d.year, d.month, d.day + 1}
	}
	if d.month < 12 {
		return Date{d.year, d.month + 1, 1}
	}
	return Date{d.year + 1, 1, 1}
}

// sakamoto_weekday is Tomohiko Sakamoto's method, shifted so that Monday is 0.
fn sakamoto_weekday(d Date) int {
	y := if d.month < 3 { d.year - 1 } else { d.year }
	return (y + y / 4 - y / 100 + y / 400 + sakamoto_offsets[d.month - 1] + d.day + 6) % 7
}

fn after(a Date, b Date) bool {
	return a.year > b.year || (a.year == b.year && (a.month > b.month
		|| (a.month == b.month && a.day > b.day)))
}

fn day_hit(r Rule, d Date, length int) bool {
	return d.day == r.month_day || (r.month_end == .clamp && r.month_day > length && d.day == length)
}

fn nth_hit(r Rule, d Date, wd int, length int) bool {
	if wd != int(r.weekday) {
		return false
	}
	return if r.nth > 0 { (d.day - 1) / 7 + 1 == r.nth } else { d.day + 7 > length }
}

// oracle_dates walks one day at a time from the start and tests each day against the definition
// of the rule, with no serials, no jumps and no period arithmetic shared with the module.
fn oracle_dates(r Rule, from Date, to Date) []Date {
	mut out := []Date{}
	mut d := r.start
	mut index := 0
	mut generated := 0
	start_offset := (sakamoto_weekday(r.start) - int(r.week_start) + 7) % 7
	for {
		if r.has_until && after(d, r.until) {
			break
		}
		length := oracle_month_length(d.year, d.month)
		months := (d.year - r.start.year) * 12 + d.month - r.start.month
		years := d.year - r.start.year
		wd := sakamoto_weekday(d)
		hit := match r.freq {
			.daily { index % r.interval == 0 }
			.weekly {
				(index + start_offset) / 7 % r.interval == 0 && (r.weekdays >> u8(wd)) & 1 == 1
			}
			.monthly_day { months % r.interval == 0 && day_hit(r, d, length) }
			.monthly_nth_weekday { months % r.interval == 0 && nth_hit(r, d, wd, length) }
			.yearly_day { years % r.interval == 0 && d.month == r.month && day_hit(r, d, length) }
			.yearly_nth_weekday {
				years % r.interval == 0 && d.month == r.month
					&& nth_hit(r, d, wd, length)
			}
		}
		if hit {
			generated++
			if r.count > 0 && generated > r.count {
				break
			}
			if d !in r.exdates && !after(from, d) {
				out << d
			}
		}
		if d == to || d == last_date {
			break
		}
		d = next_day(d)
		index++
	}
	return out
}

fn check_fails_closed(base Schedule) {
	day := ymd(2024, 1, 2)
	for d in [day, Date{}] {
		mut x := base
		add_msg := add_err(mut x, d)
		remove_msg := remove_err(mut x, d)
		assert add_msg == not_built && remove_msg == not_built
		assert expand_err(x, d, d, 1) == not_built
		assert next_err(x, d) == not_built
		assert occurs_err(x, d) == not_built
		assert !x.is_initialized() && x.exdates().len == 0 && x.excluded.len == 0
	}
}

fn test_dates_follow_the_gregorian_leap_rules() {
	for d in [ymd(2024, 2, 29), ymd(2000, 2, 29), ymd(1, 1, 1), ymd(9999, 12, 31), ymd(2023, 4, 30)] {
		assert d.is_valid()
	}
	for bad in [[2023, 2, 29], [1900, 2, 29], [2100, 2, 29], [0, 1, 1], [10000, 1, 1], [2024, 0,
		1], [2024, 13, 1], [2024, 4, 31], [2024, 1, 0], [2024, 1, 32]] {
		assert date_err(bad[0], bad[1], bad[2]) == bad_date, '${bad}'
		invalid := Date{bad[0], bad[1], bad[2]}
		assert !invalid.is_valid() && invalid.weekday() == .mon, '${bad}'
	}
	assert ymd(2024, 1, 1).weekday() == .mon && ymd(2000, 1, 1).weekday() == .sat
	assert ymd(1900, 1, 1).weekday() == .mon && ymd(1, 1, 1).weekday() == .mon
	assert ymd(9999, 12, 31).weekday() == .fri && ymd(2024, 2, 29).weekday() == .thu
	assert zero_date.weekday() == .mon && !zero_date.is_valid()
}

fn test_serials_match_a_day_by_day_walk_from_year_1_to_9999() {
	mut d := Date{1, 1, 1}
	mut serial := serial_of(d)
	mut wrong := 0
	for {
		if date_at(serial) != d || serial_of(d) != serial || day_of_week(serial) != sakamoto_weekday(d)
			|| int(d.weekday()) != sakamoto_weekday(d) {
			wrong++
		}
		if d == last_date {
			break
		}
		d = next_day(d)
		serial++
	}
	assert wrong == 0
	assert serial == last_serial && serial - serial_of(Date{1, 1, 1}) + 1 == 3_652_059
}

fn test_masks_name_the_days() {
	assert mask_weekdays == mask_mon | mask_tue | mask_wed | mask_thu | mask_fri
	assert mask_weekend == mask_sat | mask_sun && mask_all_days == mask_weekdays | mask_weekend
}

fn test_daily_interval_until_count_and_no_end() {
	every3 := sched(Rule{ start: ymd(2024, 2, 27), interval: 3, has_until: true, until: ymd(2024, 3, 10) })
	assert dates(every3, ymd(2024, 1, 1), ymd(2024, 12, 31)) == [ymd(2024, 2, 27), ymd(2024, 3, 1),
		ymd(2024, 3, 4), ymd(2024, 3, 7), ymd(2024, 3, 10)]
	assert occurs(every3, ymd(2024, 3, 10)) && !occurs(every3, ymd(2024, 3, 13))
	assert !occurs(every3, ymd(2024, 2, 24)) && !occurs(every3, ymd(2024, 3, 9))
	five := sched(Rule{ start: ymd(2024, 2, 27), count: 5 })
	assert dates(five, ymd(2024, 2, 1), ymd(2024, 3, 31)) == [ymd(2024, 2, 27), ymd(2024, 2, 28),
		ymd(2024, 2, 29), ymd(2024, 3, 1), ymd(2024, 3, 2)]
	assert !next_of(five, ymd(2024, 3, 3)).found
	open := sched(Rule{ start: ymd(2024, 2, 27) })
	assert next_of(open, ymd(9999, 12, 31)) == NextDate{true, ymd(9999, 12, 31)}
	assert next_of(open, ymd(1, 1, 1)) == NextDate{true, ymd(2024, 2, 27)}
	same_day := sched(Rule{ start: ymd(2024, 2, 27), has_until: true, until: ymd(2024, 2, 27) })
	assert dates(same_day, ymd(2024, 1, 1), ymd(2024, 12, 31)) == [ymd(2024, 2, 27)]
}

fn test_count_limits_the_generated_dates_before_exdates() {
	mut s := sched(Rule{ start: ymd(2024, 2, 27), count: 5, exdates: [ymd(2024, 2, 29)] })
	year := [ymd(2024, 1, 1), ymd(2024, 12, 31)]
	assert dates(s, year[0], year[1]) == [ymd(2024, 2, 27), ymd(2024, 2, 28), ymd(2024, 3, 1),
		ymd(2024, 3, 2)]
	added := add(mut s, ymd(2024, 3, 2))
	assert added
	assert dates(s, year[0], year[1]) == [ymd(2024, 2, 27), ymd(2024, 2, 28), ymd(2024, 3, 1)]
	removed := remove(mut s, ymd(2024, 2, 29))
	assert removed
	assert dates(s, year[0], year[1]) == [ymd(2024, 2, 27), ymd(2024, 2, 28), ymd(2024, 2, 29),
		ymd(2024, 3, 1)]
	assert !next_of(s, ymd(2024, 3, 2)).found && !occurs(s, ymd(2024, 3, 3))
	most := sched(Rule{ start: ymd(1, 1, 1), count: max_count })
	assert next_of(most, ymd(274, 10, 16)).found && !next_of(most, ymd(274, 10, 17)).found
}

fn test_month_end_clamp_and_skip() {
	clamp24 := sched(Rule{ start: ymd(2024, 1, 31), freq: .monthly_day, month_day: 31, month_end: .clamp })
	assert dates(clamp24, ymd(2024, 1, 1), ymd(2024, 5, 31)) == [ymd(2024, 1, 31), ymd(2024, 2, 29),
		ymd(2024, 3, 31), ymd(2024, 4, 30), ymd(2024, 5, 31)]
	clamp23 := sched(Rule{ start: ymd(2023, 1, 31), freq: .monthly_day, month_day: 31, month_end: .clamp })
	assert dates(clamp23, ymd(2023, 1, 1), ymd(2023, 3, 31)) == [ymd(2023, 1, 31), ymd(2023, 2, 28),
		ymd(2023, 3, 31)]
	skipping := sched(Rule{ start: ymd(2024, 1, 31), freq: .monthly_day, month_day: 31 })
	assert dates(skipping, ymd(2024, 1, 1), ymd(2024, 8, 31)) == [ymd(2024, 1, 31), ymd(2024, 3, 31),
		ymd(2024, 5, 31), ymd(2024, 7, 31), ymd(2024, 8, 31)]
	assert occurs(clamp24, ymd(2024, 2, 29)) && !occurs(skipping, ymd(2024, 2, 29))
	thirtieth := sched(Rule{
		start:     ymd(2023, 1, 1)
		freq:      .monthly_day
		month_day: 30
		has_until: true
		until:     ymd(2023, 4, 30)
	})
	assert dates(thirtieth, ymd(2023, 1, 1), ymd(2023, 12, 31)) == [ymd(2023, 1, 30), ymd(2023, 3, 30),
		ymd(2023, 4, 30)]
}

fn test_yearly_february_29_across_century_rules() {
	feb29 := Rule{
		start:     ymd(2096, 1, 1)
		freq:      .yearly_day
		month:     2
		month_day: 29
	}
	assert dates(sched(feb29), ymd(2096, 1, 1), ymd(2105, 12, 31)) == [
		ymd(2096, 2, 29),
		ymd(2104, 2, 29),
	]
	clamped := sched(Rule{ ...feb29, month_end: .clamp })
	assert dates(clamped, ymd(2096, 1, 1), ymd(2101, 12, 31)) == [ymd(2096, 2, 29), ymd(2097, 2, 28),
		ymd(2098, 2, 28), ymd(2099, 2, 28), ymd(2100, 2, 28), ymd(2101, 2, 28)]
	from1896 := sched(Rule{ ...feb29, start: ymd(1896, 1, 1), interval: 4 })
	assert dates(from1896, ymd(1896, 1, 1), ymd(1912, 12, 31)) == [ymd(1896, 2, 29), ymd(1904, 2, 29),
		ymd(1908, 2, 29), ymd(1912, 2, 29)]
	centuries := dates(sched(Rule{ ...feb29, start: ymd(2000, 1, 1), interval: 100 }), ymd(2000, 1, 1),
		last_date)
	assert centuries.len == 20 && centuries[1] == ymd(2400, 2, 29) && centuries.last() == ymd(9600, 2, 29)
	new_year_eve := sched(Rule{ start: ymd(9990, 6, 1), freq: .yearly_day, month: 12, month_day: 31 })
	eves := dates(new_year_eve, ymd(9990, 1, 1), last_date)
	assert eves.len == 10 && eves[0] == ymd(9990, 12, 31) && eves.last() == last_date
	late := sched(Rule{ start: ymd(2024, 3, 1), freq: .yearly_day, month: 1, month_day: 10 })
	assert next_of(late, ymd(2024, 3, 1)) == NextDate{true, ymd(2025, 1, 10)}
}

fn test_nth_weekday_of_the_month_and_year() {
	tue2 := sched(Rule{ start: ymd(2024, 1, 1), freq: .monthly_nth_weekday, nth: 2, weekday: .tue })
	assert dates(tue2, ymd(2024, 1, 1), ymd(2024, 4, 30)) == [ymd(2024, 1, 9), ymd(2024, 2, 13),
		ymd(2024, 3, 12), ymd(2024, 4, 9)]
	last_fri := sched(Rule{ start: ymd(2024, 1, 1), freq: .monthly_nth_weekday, nth: -1, weekday: .fri })
	assert dates(last_fri, ymd(2024, 1, 1), ymd(2024, 4, 30)) == [ymd(2024, 1, 26), ymd(2024, 2, 23),
		ymd(2024, 3, 29), ymd(2024, 4, 26)]
	mon5 := sched(Rule{ start: ymd(2024, 1, 1), freq: .monthly_nth_weekday, nth: 5, weekday: .mon })
	assert dates(mon5, ymd(2024, 1, 1), ymd(2024, 12, 31)) == [ymd(2024, 1, 29), ymd(2024, 4, 29),
		ymd(2024, 7, 29), ymd(2024, 9, 30), ymd(2024, 12, 30)]
	thanksgiving := sched(Rule{
		start:   ymd(2024, 1, 1)
		freq:    .yearly_nth_weekday
		month:   11
		nth:     4
		weekday: .thu
	})
	assert dates(thanksgiving, ymd(2024, 1, 1), ymd(2026, 12, 31)) == [
		ymd(2024, 11, 28),
		ymd(2025, 11, 27),
		ymd(2026, 11, 26),
	]
	memorial := sched(Rule{ start: ymd(2024, 1, 1), freq: .yearly_nth_weekday, month: 5, nth: -1 })
	assert dates(memorial, ymd(2024, 1, 1), ymd(2025, 12, 31)) == [ymd(2024, 5, 27), ymd(2025, 5, 26)]
}

fn test_weekly_weeks_start_on_week_start_and_skip_by_interval() {
	monday_weeks := sched(Rule{ start: ymd(2024, 1, 7), freq: .weekly, interval: 2, weekdays: mask_mon | mask_sun })
	assert dates(monday_weeks, ymd(2024, 1, 1), ymd(2024, 2, 5)) == [ymd(2024, 1, 7), ymd(2024, 1, 15),
		ymd(2024, 1, 21), ymd(2024, 1, 29), ymd(2024, 2, 4)]
	sunday_weeks := sched(Rule{
		start:      ymd(2024, 1, 7)
		freq:       .weekly
		interval:   2
		weekdays:   mask_mon | mask_sun
		week_start: .sun
	})
	assert dates(sunday_weeks, ymd(2024, 1, 1), ymd(2024, 2, 5)) == [ymd(2024, 1, 7), ymd(2024, 1, 8),
		ymd(2024, 1, 21), ymd(2024, 1, 22), ymd(2024, 2, 4), ymd(2024, 2, 5)]
	workdays := sched(Rule{ start: ymd(2024, 12, 30), freq: .weekly, weekdays: mask_weekdays })
	got := dates(workdays, ymd(2024, 12, 1), ymd(2025, 1, 12))
	assert got.len == 10 && got[2] == ymd(2025, 1, 1) && got[4] == ymd(2025, 1, 3)
	assert got[5] == ymd(2025, 1, 6) && !occurs(workdays, ymd(2025, 1, 4))
	weekends := sched(Rule{ start: ymd(2024, 1, 1), freq: .weekly, interval: 3, weekdays: mask_weekend })
	assert next_of(weekends, ymd(2024, 1, 8)) == NextDate{true, ymd(2024, 1, 27)}
}

fn test_start_bounds_the_dates_but_need_not_be_one() {
	mid := sched(Rule{ start: ymd(2024, 1, 20), freq: .monthly_day, month_day: 15, count: 3 })
	assert dates(mid, ymd(2024, 1, 1), ymd(2024, 12, 31)) == [ymd(2024, 2, 15), ymd(2024, 3, 15),
		ymd(2024, 4, 15)]
	assert !occurs(mid, ymd(2024, 1, 20)) && !occurs(mid, ymd(2024, 1, 15))
	assert next_of(mid, ymd(2000, 1, 1)) == NextDate{true, ymd(2024, 2, 15)}
}

fn test_year_9999_is_the_end() {
	two := sched(Rule{ start: ymd(9999, 12, 30), interval: 2 })
	assert dates(two, ymd(9999, 1, 1), last_date) == [ymd(9999, 12, 30)]
	assert !next_of(two, last_date).found && !occurs(two, last_date)
	every := sched(Rule{ start: ymd(9999, 12, 30) })
	assert dates(every, ymd(9999, 12, 30), last_date) == [ymd(9999, 12, 30), last_date]
	week := sched(Rule{ start: ymd(9999, 12, 27), freq: .weekly, weekdays: mask_all_days })
	assert dates(week, ymd(9999, 12, 1), last_date).len == 5
	end31 := sched(Rule{ start: ymd(9999, 11, 1), freq: .monthly_day, month_day: 31, count: 4 })
	assert dates(end31, ymd(9999, 1, 1), last_date) == [last_date]
	never := sched(Rule{ start: ymd(9998, 4, 1), freq: .monthly_day, month_day: 31, interval: 12 })
	assert !next_of(never, ymd(9998, 4, 1)).found
}

fn test_expand_limits_and_arguments() {
	daily := sched(Rule{ start: ymd(2000, 1, 1) })
	full := daily.expand(ymd(2000, 1, 1), ymd(2100, 1, 1), max_expand_results)!
	assert full.len == 4096 && full.last() == ymd(2011, 3, 19)
	assert daily.expand(ymd(2000, 1, 5), ymd(2100, 1, 1), 3)! == [ymd(2000, 1, 5), ymd(2000, 1, 6),
		ymd(2000, 1, 7)]
	assert daily.expand(ymd(2000, 1, 5), ymd(2000, 1, 5), 1)! == [ymd(2000, 1, 5)]
	assert expand_err(daily, ymd(2000, 1, 1), ymd(2000, 1, 2), 0) == bad_limit
	assert expand_err(daily, ymd(2000, 1, 1), ymd(2000, 1, 2), max_expand_results + 1) == bad_limit
	assert expand_err(daily, ymd(2000, 1, 2), ymd(2000, 1, 1), 1) == bad_range
	assert expand_err(daily, Date{2000, 2, 30}, ymd(2000, 3, 1), 1) == bad_date
	assert expand_err(daily, ymd(2000, 1, 1), Date{10000, 1, 1}, 1) == bad_date
	assert next_err(daily, Date{}) == bad_date && occurs_err(daily, Date{1999, 2, 29}) == bad_date
	assert daily.expand(ymd(1999, 1, 1), ymd(1999, 12, 31), 10)!.len == 0
}

fn test_rules_that_set_unused_or_out_of_range_fields_are_refused() {
	s0 := ymd(2024, 1, 1)
	weekly := Rule{
		start:    s0
		freq:     .weekly
		weekdays: mask_mon
	}
	by_day := Rule{
		start:     s0
		freq:      .monthly_day
		month_day: 1
	}
	by_nth := Rule{
		start: s0
		freq:  .monthly_nth_weekday
		nth:   1
	}
	yearly := Rule{
		start:     s0
		freq:      .yearly_day
		month:     2
		month_day: 29
	}
	mut too_many_dates := []Date{}
	for i in 0 .. max_exdates + 1 {
		too_many_dates << date_at(serial_of(s0) + i)
	}
	refusals := [
		Refusal{Rule{}, bad_start},
		Refusal{Rule{
			start: Date{2023, 2, 29}
		}, bad_start},
		Refusal{Rule{ start: s0, interval: 0 }, bad_interval},
		Refusal{Rule{ start: s0, interval: max_interval + 1 }, bad_interval},
		Refusal{Rule{ start: s0, count: -1 }, bad_count},
		Refusal{Rule{ start: s0, count: max_count + 1 }, bad_count},
		Refusal{Rule{ start: s0, count: 1, has_until: true, until: s0 }, count_and_until},
		Refusal{Rule{ start: s0, has_until: true }, bad_until},
		Refusal{Rule{ start: s0, has_until: true, until: ymd(2023, 12, 31) }, bad_until},
		Refusal{Rule{
			start:     s0
			has_until: true
			until:     Date{2024, 2, 30}
		}, bad_until},
		Refusal{Rule{ start: s0, until: ymd(2024, 2, 1) }, stray_until},
		Refusal{Rule{ start: s0, weekdays: mask_mon }, bad_fields},
		Refusal{Rule{ start: s0, week_start: .tue }, bad_fields},
		Refusal{Rule{ start: s0, month_day: 1 }, bad_fields},
		Refusal{Rule{ start: s0, nth: 1 }, bad_fields},
		Refusal{Rule{ start: s0, weekday: .fri }, bad_fields},
		Refusal{Rule{ start: s0, month: 1 }, bad_fields},
		Refusal{Rule{ start: s0, month_end: .clamp }, bad_fields},
		Refusal{Rule{ ...weekly, weekdays: 0 }, bad_fields},
		Refusal{Rule{ ...weekly, weekdays: 0x80 | mask_mon }, bad_fields},
		Refusal{Rule{ ...weekly, month_day: 1 }, bad_fields},
		Refusal{Rule{ ...weekly, month_end: .clamp }, bad_fields},
		Refusal{Rule{ ...by_day, month_day: 0 }, bad_fields},
		Refusal{Rule{ ...by_day, month_day: 32 }, bad_fields},
		Refusal{Rule{ ...by_day, month_day: -1 }, bad_fields},
		Refusal{Rule{ ...by_day, month: 1 }, bad_fields},
		Refusal{Rule{ ...by_day, weekday: .tue }, bad_fields},
		Refusal{Rule{ ...by_day, week_start: .sun }, bad_fields},
		Refusal{Rule{ ...by_nth, nth: 0 }, bad_fields},
		Refusal{Rule{ ...by_nth, nth: 6 }, bad_fields},
		Refusal{Rule{ ...by_nth, nth: -2 }, bad_fields},
		Refusal{Rule{ ...by_nth, month_day: 1 }, bad_fields},
		Refusal{Rule{ ...by_nth, month_end: .clamp }, bad_fields},
		Refusal{Rule{ ...by_nth, weekdays: mask_mon }, bad_fields},
		Refusal{Rule{ ...yearly, month: 0 }, bad_fields},
		Refusal{Rule{ ...yearly, month: 13 }, bad_fields},
		Refusal{Rule{ ...yearly, month_day: 30 }, bad_fields},
		Refusal{Rule{ ...yearly, month: 4, month_day: 31 }, bad_fields},
		Refusal{Rule{ ...yearly, month_day: 0 }, bad_fields},
		Refusal{Rule{ ...yearly, nth: 1 }, bad_fields},
		Refusal{Rule{ ...yearly, freq: .yearly_nth_weekday }, bad_fields},
		Refusal{Rule{ ...yearly, freq: .yearly_nth_weekday, month_day: 0, nth: 1, month: 0 }, bad_fields},
		Refusal{Rule{ start: s0, exdates: too_many_dates }, too_many},
		Refusal{Rule{ start: s0, exdates: [Date{2024, 2, 30}] }, bad_date},
		Refusal{Rule{ start: s0, exdates: [ymd(2024, 3, 1), s0, ymd(2024, 3, 1)] }, repeated},
	]
	for i, refusal in refusals {
		assert rule_err(refusal.rule) == refusal.msg, 'refusal ${i}'
	}
	accepted := [
		Rule{ start: s0, interval: max_interval },
		Rule{ start: s0, count: max_count },
		Rule{ start: s0, has_until: true, until: s0 },
		Rule{ ...weekly, weekdays: mask_all_days, week_start: .sun },
		Rule{ ...by_day, month_day: 31, month_end: .clamp },
		Rule{ ...by_nth, nth: -1, weekday: .sun },
		Rule{ ...by_nth, nth: 5 },
		yearly,
		Rule{ ...yearly, month: 12, month_day: 31 },
		Rule{ ...yearly, freq: .yearly_nth_weekday, month_day: 0, nth: 2, month: 12 },
		Rule{ start: s0, exdates: too_many_dates[1..].clone() },
	]
	for i, rule in accepted {
		assert rule_err(rule) == '', 'accepted ${i}'
	}
	assert sched(Rule{ start: s0, exdates: too_many_dates[1..].clone() }).exdates().len == max_exdates
}

fn test_unnamed_enum_values_are_refused() {
	s0 := ymd(2024, 1, 1)
	for value in [6, 42, -1] {
		assert rule_err(Rule{ start: s0, freq: unsafe { Frequency(value) } }) == unnamed
	}
	for value in [7, 42, -1] {
		nth := Rule{
			start:   s0
			freq:    .monthly_nth_weekday
			nth:     1
			weekday: unsafe { Weekday(value) }
		}
		assert rule_err(nth) == unnamed
		week := Rule{
			start:      s0
			freq:       .weekly
			weekdays:   mask_mon
			week_start: unsafe { Weekday(value) }
		}
		assert rule_err(week) == unnamed
	}
	for value in [2, 42, -1] {
		policy := Rule{
			start:     s0
			freq:      .monthly_day
			month_day: 31
			month_end: unsafe { MonthEndPolicy(value) }
		}
		assert rule_err(policy) == unnamed
	}
	bad := [42]
	assert rule_err(Rule{ start: s0, freq: unsafe { Frequency(bad[0]) } }) == unnamed
}

fn test_exdates_stay_sorted_unique_and_bounded() {
	mut s := sched(Rule{ start: ymd(2024, 1, 1) })
	a1 := add(mut s, ymd(2024, 1, 5))
	a2 := add(mut s, ymd(2024, 1, 3))
	a3 := add(mut s, ymd(2023, 1, 1))
	a4 := add(mut s, ymd(2024, 1, 3))
	assert a1 && a2 && a3 && !a4
	assert s.exdates() == [ymd(2023, 1, 1), ymd(2024, 1, 3), ymd(2024, 1, 5)]
	assert !occurs(s, ymd(2024, 1, 3)) && occurs(s, ymd(2024, 1, 4))
	assert next_of(s, ymd(2024, 1, 5)) == NextDate{true, ymd(2024, 1, 6)}
	r1 := remove(mut s, ymd(2024, 1, 4))
	r2 := remove(mut s, ymd(2024, 1, 3))
	assert !r1 && r2 && occurs(s, ymd(2024, 1, 3)) && s.exdates().len == 2
	e1 := add_err(mut s, Date{2024, 2, 30})
	e2 := remove_err(mut s, zero_date)
	assert e1 == bad_date && e2 == bad_date && s.exdates().len == 2
	mut fresh := 0
	for i in 0 .. max_exdates - 2 {
		if add(mut s, date_at(serial_of(ymd(2025, 1, 1)) + i)) {
			fresh++
		}
	}
	before := s.exdates()
	assert fresh == max_exdates - 2 && before.len == max_exdates
	e3 := add_err(mut s, ymd(2030, 1, 1))
	assert e3 == too_many && s.exdates() == before
	a5 := add(mut s, ymd(2024, 1, 5))
	assert !a5 && s.exdates() == before
	r3 := remove(mut s, ymd(2024, 1, 5))
	a6 := add(mut s, ymd(2030, 1, 1))
	assert r3 && a6 && s.exdates().last() == ymd(2030, 1, 1) && s.exdates().len == max_exdates
}

fn test_value_copies_are_independent() {
	mut source := [ymd(2024, 1, 9), ymd(2024, 1, 5), ymd(2024, 1, 12)]
	base := sched(Rule{ start: ymd(2024, 1, 1), exdates: source })
	source[0] = ymd(2024, 1, 2)
	want := [ymd(2024, 1, 5), ymd(2024, 1, 9), ymd(2024, 1, 12)]
	assert base.exdates() == want && occurs(base, ymd(2024, 1, 2))
	mut copy_a := base
	added := add(mut copy_a, ymd(2024, 1, 1))
	assert added && base.exdates() == want && copy_a.exdates().len == 4 && occurs(base, ymd(2024, 1, 1))
	mut copy_b := base
	removed := remove(mut copy_b, ymd(2024, 1, 5))
	assert removed && base.exdates() == want && copy_b.exdates() == want[1..]
	assert !occurs(base, ymd(2024, 1, 5)) && occurs(copy_b, ymd(2024, 1, 5))
	mut out := base.exdates()
	out[0] = ymd(2030, 1, 1)
	assert base.exdates() == want
}

fn test_zero_value_and_decoded_schedules_fail_closed() {
	check_fails_closed(Schedule{})
	rule := '"rule":{"start":{"year":2024,"month":1,"day":1},"interval":1,"count":3}'
	fields := '"first":739191,"last":3652364,"excluded":[{"year":2024,"month":1,"day":2}]'
	decoded := json2.decode[Schedule]('{"initialized":true,${rule},${fields}}')!
	check_fails_closed(decoded)
	assert decoded.first == 0 && decoded.last == 0 && decoded.rule.start == zero_date
	assert decoded.rule.count == 0
}

// The example in README.md, without the module prefix.
fn test_readme_example() {
	mut rent := new_schedule(Rule{
		start:     date(2024, 1, 31)!
		freq:      .monthly_day
		month_day: 31
		month_end: .clamp
		count:     12
	})!
	first := rent.expand(date(2024, 1, 1)!, date(2024, 12, 31)!, 3)!
	assert first[1] == date(2024, 2, 29)! // Clamped to the end of February.
	rent.add_exdate(first[1])!
	next := rent.next_on_or_after(first[1])!
	assert next.found && next.date == date(2024, 3, 31)!
	assert first == [date(2024, 1, 31)!, date(2024, 2, 29)!, date(2024, 3, 31)!]
	assert rent.occurs_on(date(2024, 12, 31)!)!
	assert rent.occurs_on(date(2025, 1, 31)!)! == false
}

fn test_random_rules_match_a_day_by_day_oracle() {
	mut g := Lcg{
		state: 20241231
	}
	mut checked := 0
	for round in 0 .. 360 {
		freq := all_freqs[round % all_freqs.len]
		year := start_years[g.below(start_years.len)]
		month := 1 + g.below(12)
		start := Date{year, month, 1 + g.below(oracle_month_length(year, month))}
		yearly := freq in [.yearly_day, .yearly_nth_weekday]
		by_day := freq in [.monthly_day, .yearly_day]
		by_nth := freq in [.monthly_nth_weekday, .yearly_nth_weekday]
		rule_month := if yearly { 1 + g.below(12) } else { 0 }
		longest := if yearly { oracle_month_length(2000, rule_month) } else { 31 }
		mut month_day := if by_day { 1 + g.below(longest) } else { 0 }
		if by_day && !yearly && g.below(3) == 0 {
			month_day = 29 + g.below(3)
		}
		horizon := match freq {
			.daily, .weekly { 900 }
			.monthly_day, .monthly_nth_weekday { 4000 }
			else { 12000 }
		}
		end_serial := if serial_of(start) + horizon > last_serial {
			last_serial
		} else {
			serial_of(start) + horizon
		}
		window_end := date_at(end_serial)
		mut rule := Rule{
			start:      start
			freq:       freq
			interval:   intervals[g.below(intervals.len)]
			weekdays:   if freq == .weekly { u8(1 + g.below(127)) } else { u8(0) }
			week_start: if freq == .weekly { weekday_order[g.below(7)] } else { Weekday.mon }
			month_day:  month_day
			nth:        if by_nth { nth_choices[g.below(nth_choices.len)] } else { 0 }
			weekday:    if by_nth { weekday_order[g.below(7)] } else { Weekday.mon }
			month:      rule_month
			month_end:  if by_day && g.below(2) == 0 {
				MonthEndPolicy.clamp
			} else {
				MonthEndPolicy.skip
			}
		}
		ending := g.below(10)
		if ending < 3 {
			rule = Rule{
				...rule
				count: 1 + g.below(25)
			}
		} else if ending < 5 {
			rule = Rule{
				...rule
				has_until: true
				until:     date_at(serial_of(start) + g.below(end_serial - serial_of(start) + 1))
			}
		}
		every := oracle_dates(rule, start, window_end)
		mut exdates := []Date{}
		for _ in 0 .. g.below(5) {
			pick := if every.len > 0 && g.below(10) < 7 {
				every[g.below(every.len)]
			} else {
				date_at(serial_of(start) + g.below(end_serial - serial_of(start) + 1))
			}
			if pick !in exdates {
				exdates << pick
			}
		}
		rule = Rule{
			...rule
			exdates: exdates
		}
		s := sched(rule)
		kept := oracle_dates(rule, start, window_end)
		from := if year > 2 { date_at(serial_of(start) - 40 + g.below(240)) } else { start }
		assert dates(s, from, window_end) == oracle_dates(rule, from, window_end), 'round ${round}'
		assert dates(s, start, window_end) == kept, 'round ${round}'
		for _ in 0 .. 8 {
			probe := date_at(serial_of(start) + g.below(end_serial - serial_of(start) + 1))
			assert occurs(s, probe) == (probe in kept), 'round ${round} ${probe}'
			later := kept.filter(!after(probe, it))
			next := next_of(s, probe)
			if later.len > 0 {
				assert next == NextDate{true, later[0]}, 'round ${round} ${probe}'
			} else {
				assert !next.found || after(next.date, window_end), 'round ${round} ${probe}'
			}
			checked++
		}
	}
	assert checked == 360 * 8
}
