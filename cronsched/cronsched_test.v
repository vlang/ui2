module cronsched

import x.json2

fn at(y int, mo int, d int, h int, mi int) DateTime {
	return DateTime{
		year:   y
		month:  mo
		day:    d
		hour:   h
		minute: mi
	}
}

fn must(expr string) Schedule {
	return parse(expr) or { panic('parse failed') }
}

fn rejects(expr string) bool {
	parse(expr) or { return true }
	return false
}

fn utf8(cp int) string {
	mut b := []u8{}
	if cp < 0x80 {
		b << u8(cp)
	} else if cp < 0x800 {
		b << u8(0xc0 | (cp >> 6))
		b << u8(0x80 | (cp & 0x3f))
	} else if cp < 0x10000 {
		b << u8(0xe0 | (cp >> 12))
		b << u8(0x80 | ((cp >> 6) & 0x3f))
		b << u8(0x80 | (cp & 0x3f))
	} else {
		b << u8(0xf0 | (cp >> 18))
		b << u8(0x80 | ((cp >> 12) & 0x3f))
		b << u8(0x80 | ((cp >> 6) & 0x3f))
		b << u8(0x80 | (cp & 0x3f))
	}
	return b.bytestr()
}

fn raw(bytes []u8) string {
	return bytes.bytestr()
}

fn same(a []DateTime, b []DateTime) bool {
	if a.len != b.len {
		return false
	}
	for i in 0 .. a.len {
		if ord(a[i]) != ord(b[i]) {
			return false
		}
	}
	return true
}

fn ord(d DateTime) i64 {
	return i64(d.year) * 100000000 + i64(d.month) * 1000000 + i64(d.day) * 10000 + i64(d.hour) * 100 +
		i64(d.minute)
}

fn eq(a DateTime, b DateTime) bool {
	return ord(a) == ord(b)
}

fn test_parse_accepts() {
	ok := ['* * * * *', '0 0 1 1 *', '*/15 9-17 * * mon-fri', '0,30 8,20 1,15 JAN,dec sun,Sat',
		'59 23 31 12 6', '0 0 * * 7', '5-59/10 0-23/2 1-31/3 1-12/5 0-6/2', '1 2 3 4 5', '0\t0\t*   *\t*',
		'00 00 01 01 00', '0 0 * * 5-7', '0 0 * * 7-7', '0 0 * * FRI-7', '*,1 * * * *', '1,1,1 * * * *',
		'*/60 * * * *', '*/99 * * * *']
	for e in ok {
		parse(e) or { assert false, 'rejected valid expression: ${e}' }
	}
}

fn test_parse_rejects() {
	bad := ['', ' ', '* * * *', '* * * * * *', '60 * * * *', '* 24 * * *', '* * 0 * *', '* * 32 * *',
		'* * * 0 *', '* * * 13 *', '* * * * 8', '5-3 * * * *', '1-2-3 * * * *', '*/0 * * * *',
		'1-5/0 * * * *', '*/100 * * * *', '1-5/100 * * * *', '*/1/2 * * * *', '** * * * *', '+1 * * * *',
		'-1 * * * *', '1,,2 * * * *', ',1 * * * *', '1, * * * *', '1/5 * * * *', '5/2 * * * *',
		'* * 1/2 * *', '* * * * 1/2', '1- * * * *', '-5 * * * *', '*-5 * * * *', '1-* * * * *',
		'*/ * * * *', '/5 * * * *', '* * * * 7-5', '* * * * FRI-SUN', 'JAN * * * *', '* * * * *-',
		'* * * FOO *', '* * * * SUNDAY', '* * * JA *', '* * * * MO', ' * * * * *', '* * * * * ',
		'\t* * * * *', '* * * * *\t', '* * * * *\n', '* * * * *\r', '* * *\v* *', '* * *\f* *',
		'*\n* * * *', '123 * * * *', '* * * * 1,', '1-5,,7 * * * *', '0x1 * * * *', '1.5 * * * *',
		'@reboot', '@daily extra', '@ daily', '@', '@dailyy', '@dail', '@daily ', ' @daily', '@daily\n',
		'@yearly @daily', '@@daily']
	for e in bad {
		assert rejects(e), 'accepted invalid expression index ${bad.index(e)}'
	}
	assert rejects('* '.repeat(128))
	assert rejects('0'.repeat(max_expr_bytes + 1))
	assert rejects('1,'.repeat(200) + '1')
}

fn test_expression_length_limit() {
	assert !rejects('1,'.repeat(100) + '1 * * * *')
	assert !rejects('*' + ' '.repeat(max_expr_bytes - 8) + '* * * *')
	assert rejects('*' + ' '.repeat(max_expr_bytes - 7) + '* * * *')
	assert ('*' + ' '.repeat(max_expr_bytes - 8) + '* * * *').len == max_expr_bytes
}

fn test_rejects_bad_utf8() {
	cases := [
		[u8(0xc0), 0x80],
		[u8(0xc1), 0xbf],
		[u8(0xe0), 0x80, 0x80],
		[u8(0xe0), 0x9f, 0xbf],
		[u8(0xf0), 0x80, 0x80, 0x80],
		[u8(0xf0), 0x8f, 0xbf, 0xbf],
		[u8(0xed), 0xa0, 0x80],
		[u8(0xed), 0xbf, 0xbf],
		[u8(0xf4), 0x90, 0x80, 0x80],
		[u8(0xf5), 0x80, 0x80, 0x80],
		[u8(0xff)],
		[u8(0xfe)],
		[u8(0x80)],
		[u8(0xbf)],
		[u8(0xc3)],
		[u8(0xe2), 0x82],
		[u8(0xf0), 0x9f, 0x98],
		[u8(0xc3), 0x28],
		[u8(0xe2), 0x28, 0xa1],
		[u8(0xf0), 0x28, 0x8c, 0xbc],
	]
	for c in cases {
		assert rejects('* * * * ' + raw(c))
		assert rejects(raw(c) + ' * * * *')
		assert rejects('* * * * *' + raw(c))
	}
	// Well-formed but meaningless text is still not a cron token.
	assert rejects('* * * * ' + utf8(0xe9))
	assert rejects('* * * * ' + utf8(0x1f600))
	assert rejects('* * * * ' + utf8(0x10ffff))
	assert rejects(raw([u8(0xc3)]))
	assert rejects(raw([u8(0xe2), 0x82]))
}

fn test_rejects_controls_bidi_and_white_space() {
	for cp in 0 .. 0x20 {
		e := '* * * * *' + raw([u8(cp)])
		assert rejects('*' + raw([u8(cp)]) + ' * * * *') || cp == 0x09
		assert rejects(e) || cp == 0x09
		assert rejects(raw([u8(cp)]) + '* * * * *') || cp == 0x09
	}
	assert rejects('*\x7f * * * *')
	for cp in 0x80 .. 0xa1 {
		assert rejects('* * * * *' + utf8(cp))
		assert rejects('*' + utf8(cp) + ' * * * *')
		assert rejects('* ' + utf8(cp) + '* * * *')
	}
	mut bidi := [0x061c, 0x200e, 0x200f, 0x2066, 0x2067, 0x2068, 0x2069]
	for cp in 0x202a .. 0x202f {
		bidi << cp
	}
	assert bidi.len == 12
	mut ws := [0x0a, 0x0b, 0x0c, 0x0d, 0x85, 0xa0, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000]
	for cp in 0x2000 .. 0x200b {
		ws << cp
	}
	assert ws.len == 23
	mut all := bidi.clone()
	all << ws
	for cp in all {
		t := utf8(cp)
		assert rejects('* * * * *' + t), 'trailing ${cp}'
		assert rejects(t + '* * * * *'), 'leading ${cp}'
		assert rejects('*' + t + ' * * * *'), 'inner ${cp}'
		assert rejects('* * *' + t + '* *'), 'separator ${cp}'
		assert rejects('@daily' + t), 'nickname ${cp}'
		assert rejects('@dai' + t + 'ly'), 'nickname inner ${cp}'
	}
	// Zero-width characters outside the two sets are still not cron text.
	assert rejects('*' + utf8(0x200b) + ' * * * *')
	assert rejects('*' + utf8(0xfeff) + ' * * * *')
}

fn test_errors_do_not_echo_input() {
	secrets := ['SECRETTOKEN * * * *', '@SECRETTOKEN', '* * * * SECRETTOKEN', '99 * * * SECRETTOKEN',
		'1/5 SECRETTOKEN * * *', '* * * * *\x01SECRETTOKEN', '*,SECRETTOKEN * * * *',
		'SECRETTOKEN-9 * * * *', raw([u8(0xff)]) + 'SECRETTOKEN', '*/SECRETTOKEN * * * *']
	for e in secrets {
		parse(e) or {
			assert !err.msg().contains('SECRET')
			assert err.msg().starts_with('cron:')
			continue
		}
		assert false, 'should have been rejected'
	}
}

fn test_nicknames() {
	cases := {
		'@yearly':   '0 0 1 1 *'
		'@annually': '0 0 1 1 *'
		'@monthly':  '0 0 1 * *'
		'@weekly':   '0 0 * * 0'
		'@daily':    '0 0 * * *'
		'@hourly':   '0 * * * *'
	}
	for nick, expanded in cases {
		a := must(nick)
		b := must(expanded)
		assert a.min_mask == b.min_mask
		assert a.hour_mask == b.hour_mask
		assert a.dom_mask == b.dom_mask
		assert a.month_mask == b.month_mask
		assert a.dow_mask == b.dow_mask
		assert a.dom_star == b.dom_star
		assert a.dow_star == b.dow_star
		for variant in [nick.to_upper(), '@' + nick[1..].to_upper(),
			'@DaIlY'.to_lower().replace('daily', nick[1..])] {
			c := must(variant)
			assert c.min_mask == a.min_mask && c.dow_mask == a.dow_mask && c.dom_mask == a.dom_mask
		}
	}
	w := must('@weekly')
	assert w.next_after(at(2024, 3, 13, 5, 5))! == at(2024, 3, 17, 0, 0)
	h := must('@HOURLY')
	assert h.next_after(at(2024, 3, 13, 5, 5))! == at(2024, 3, 13, 6, 0)
	y := must('@Yearly')
	assert y.next_after(at(2024, 1, 1, 0, 0))! == at(2025, 1, 1, 0, 0)
	m := must('@monthly')
	assert m.next_after(at(2024, 12, 31, 23, 59))! == at(2025, 1, 1, 0, 0)
	d := must('@daily')
	assert d.next_after(at(2024, 2, 28, 12, 0))! == at(2024, 2, 29, 0, 0)
	assert !m.dom_star && m.dow_star && !y.dom_star && y.dow_star && d.dom_star && d.dow_star
}

fn test_names_and_weekday_seven() {
	names := ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']
	for i, n in names {
		for v in [n, n.to_upper(), n.capitalize()] {
			s := must('0 0 1 ${v} *')
			assert s.month_mask == u16(1) << u16(i + 1)
		}
	}
	days := ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat']
	for i, n in days {
		for v in [n, n.to_upper(), n.capitalize()] {
			s := must('0 0 * * ${v}')
			assert s.dow_mask == u8(1) << u8(i)
		}
	}
	assert must('0 0 * * 7').dow_mask == 1
	assert must('0 0 * * 0,7').dow_mask == 1
	assert must('0 0 * * 5-7').dow_mask == 0b1100001
	assert must('0 0 * * fri-7').dow_mask == 0b1100001
	assert must('0 0 * * 7-7').dow_mask == 1
	assert must('0 0 * * 0-7').dow_mask == 0x7f
	assert must('0 0 * * 1-7/2').dow_mask == 0b0101011
	assert must('0 0 * * */2').dow_mask == 0b1010101
	assert must('0 0 * * mon-fri').dow_mask == 0b0111110
	assert must('0 0 1 jan-mar,DEC *').month_mask == (u16(1) << 12) | 0b1110
	assert rejects('0 0 * * 7-6')
	assert rejects('0 0 * * sat-sun')
	assert rejects('0 0 * * 8')
	assert rejects('0 0 * * 6-8')
	assert rejects('0 0 * * 0-9')
	assert rejects('0 0 * 0 *')
	assert rejects('0 0 * jan-13 *')
	// Friday 2024-01-05, Saturday 06, Sunday 07, Monday 08.
	s := must('0 0 * * 5-7')
	assert s.matches(at(2024, 1, 5, 0, 0))!
	assert s.matches(at(2024, 1, 6, 0, 0))!
	assert s.matches(at(2024, 1, 7, 0, 0))!
	assert !s.matches(at(2024, 1, 8, 0, 0))!
	assert !s.matches(at(2024, 1, 4, 0, 0))!
}

fn test_field_syntax_masks() {
	s := must('1,5-7,*/20 */12 2-30/14 */6 *')
	assert s.min_mask == (u64(1) << 1) | (u64(7) << 5) | 1 | (u64(1) << 20) | (u64(1) << 40)
	assert s.hour_mask == 1 | (u32(1) << 12)
	assert s.dom_mask == (u32(1) << 2) | (u32(1) << 16) | (u32(1) << 30)
	assert s.month_mask == (u16(1) << 1) | (u16(1) << 7)
	assert s.dow_star && !s.dom_star
	assert s.dow_mask == 0x7f
	t := must('*/59 * * * *')
	assert t.min_mask == 1 | (u64(1) << 59)
	assert must('* * * * *').min_mask == (u64(1) << 60) - 1
	assert must('* * * * *').dom_mask == ((u32(1) << 31) - 1) << 1
	assert must('7-7/50 * * * *').min_mask == u64(1) << 7
}

fn test_day_rule() {
	// The 13th or any Friday: both day fields restricted means OR.
	or_s := must('0 0 13 * 5')
	assert or_s.matches(at(2024, 9, 13, 0, 0))!
	assert or_s.matches(at(2024, 9, 6, 0, 0))!
	assert or_s.matches(at(2024, 10, 13, 0, 0))!
	assert !or_s.matches(at(2024, 10, 14, 0, 0))!
	assert or_s.next_after(at(2024, 9, 13, 0, 0))! == at(2024, 9, 20, 0, 0)
	assert or_s.next_after(at(2024, 9, 27, 0, 0))! == at(2024, 10, 4, 0, 0)
	assert or_s.next_after(at(2024, 10, 4, 0, 0))! == at(2024, 10, 11, 0, 0)
	assert or_s.next_after(at(2024, 10, 11, 0, 0))! == at(2024, 10, 13, 0, 0)
	assert or_s.prev_before(at(2024, 10, 13, 0, 0))! == at(2024, 10, 11, 0, 0)
	// A star on either side means AND with an always-true mask.
	only_dom := must('0 0 13 * *')
	assert only_dom.matches(at(2024, 10, 13, 0, 0))!
	assert !only_dom.matches(at(2024, 10, 11, 0, 0))!
	only_dow := must('0 0 * * 5')
	assert only_dow.matches(at(2024, 10, 11, 0, 0))!
	assert !only_dow.matches(at(2024, 10, 13, 0, 0))!
	// '*/1' and '1-31' are not stars, so they switch to OR and match every day.
	assert !must('0 0 */1 * 5').dom_star
	assert must('0 0 */1 * 5').matches(at(2024, 10, 14, 0, 0))!
	assert must('0 0 1-31 * 5').matches(at(2024, 10, 14, 0, 0))!
	assert must('0 0 * * */1').matches(at(2024, 10, 14, 0, 0))!
	assert must('0 0 * * 0-6').matches(at(2024, 10, 14, 0, 0))!
	assert must('0 0 * * 1-7').matches(at(2024, 10, 13, 0, 0))!
	assert must('0 0 * * *').dom_star && must('0 0 * * *').dow_star
	assert !must('0 0 *,1 * *').dom_star
	// '*/2' is restricted, and the '*' weekday matches every day, so only odd days match.
	step := must('0 0 */2 * *')
	assert step.matches(at(2024, 10, 1, 0, 0))!
	assert !step.matches(at(2024, 10, 2, 0, 0))!
	// Both restricted with steps: odd days OR Fridays.
	both := must('0 0 */2 * fri')
	assert both.matches(at(2024, 10, 4, 0, 0))!
	assert both.matches(at(2024, 10, 3, 0, 0))!
	assert !both.matches(at(2024, 10, 2, 0, 0))!
	// Restricted day-of-month only matters in months that have the day.
	assert !must('0 0 31 4 *').matches(at(2024, 4, 30, 0, 0))!
	assert must('0 0 31 * *').next_after(at(2024, 4, 1, 0, 0))! == at(2024, 5, 31, 0, 0)
}

fn test_feb_29_across_centuries() {
	s := must('0 0 29 2 *')
	assert s.next_after(at(1900, 1, 1, 0, 0))! == at(1904, 2, 29, 0, 0)
	assert s.next_after(at(1896, 2, 29, 0, 0))! == at(1904, 2, 29, 0, 0)
	assert s.next_after(at(1999, 1, 1, 0, 0))! == at(2000, 2, 29, 0, 0)
	assert s.next_after(at(2000, 2, 29, 0, 0))! == at(2004, 2, 29, 0, 0)
	assert s.next_after(at(2096, 2, 29, 0, 0))! == at(2104, 2, 29, 0, 0)
	assert s.next_after(at(2096, 3, 1, 0, 0))! == at(2104, 2, 29, 0, 0)
	assert s.next_after(at(2100, 1, 1, 0, 0))! == at(2104, 2, 29, 0, 0)
	assert s.next_after(at(2100, 12, 31, 23, 59))! == at(2104, 2, 29, 0, 0)
	assert s.prev_before(at(2104, 2, 29, 0, 0))! == at(2096, 2, 29, 0, 0)
	assert s.prev_before(at(2100, 12, 31, 23, 59))! == at(2096, 2, 29, 0, 0)
	assert s.prev_before(at(2000, 2, 29, 0, 0))! == at(1996, 2, 29, 0, 0)
	assert s.prev_before(at(2000, 3, 1, 0, 0))! == at(2000, 2, 29, 0, 0)
	assert s.prev_before(at(1904, 2, 29, 0, 0))! == at(1896, 2, 29, 0, 0)
	assert s.matches(at(2000, 2, 29, 0, 0))!
	assert s.matches(at(2096, 2, 29, 0, 0))!
	assert s.matches(at(2104, 2, 29, 0, 0))!
	assert !s.matches(at(2000, 2, 28, 0, 0))!
	assert !s.matches(at(2000, 3, 1, 0, 0))!
	assert !is_valid_datetime(at(1900, 2, 29, 0, 0))
	assert !is_valid_datetime(at(2100, 2, 29, 0, 0))
	assert is_valid_datetime(at(2000, 2, 29, 0, 0))
	assert is_valid_datetime(at(2104, 2, 29, 0, 0))
	if _ := s.matches(at(2100, 2, 29, 0, 0)) {
		assert false, 'expected an error'
	}
	got := s.next_n(at(1899, 1, 1, 0, 0), 5)!
	assert same(got, [at(1904, 2, 29, 0, 0), at(1908, 2, 29, 0, 0), at(1912, 2, 29, 0, 0),
		at(1916, 2, 29, 0, 0), at(1920, 2, 29, 0, 0)])
	sparse := must('0 0 29 2 *').between(at(2090, 1, 1, 0, 0), at(2110, 1, 1, 0, 0), 100)!
	assert same(sparse, [at(2092, 2, 29, 0, 0), at(2096, 2, 29, 0, 0), at(2104, 2, 29, 0, 0),
		at(2108, 2, 29, 0, 0)])
	// Never-matching schedules must terminate quickly with an error.
	never := must('0 0 31 2 *')
	if _ := never.next_after(at(2000, 1, 1, 0, 0)) {
		assert false, 'expected an error'
	}
	if _ := never.prev_before(at(2000, 1, 1, 0, 0)) {
		assert false, 'expected an error'
	}
	assert never.next_n(at(2000, 1, 1, 0, 0), 10)!.len == 0
	assert never.between(at(1, 1, 1, 0, 0), at(9999, 12, 31, 23, 59), 10)!.len == 0
	assert must('0 0 30 2 *').between(at(1, 1, 1, 0, 0), at(9999, 12, 31, 23, 59), 10)!.len == 0
	assert rejects('0 0 32 2 *')
}

fn test_year_boundaries() {
	all := must('* * * * *')
	assert all.next_after(at(9999, 12, 31, 23, 58))! == at(9999, 12, 31, 23, 59)
	if _ := all.next_after(at(9999, 12, 31, 23, 59)) {
		assert false, 'expected an error'
	} else {
		assert err.msg().starts_with('cron:')
	}
	assert all.prev_before(at(1, 1, 1, 0, 1))! == at(1, 1, 1, 0, 0)
	if _ := all.prev_before(at(1, 1, 1, 0, 0)) {
		assert false, 'expected an error'
	} else {
		assert err.msg().starts_with('cron:')
	}
	assert all.next_after(at(1, 1, 1, 0, 0))! == at(1, 1, 1, 0, 1)
	assert all.prev_before(at(9999, 12, 31, 23, 59))! == at(9999, 12, 31, 23, 58)
	assert all.next_after(at(1999, 12, 31, 23, 59))! == at(2000, 1, 1, 0, 0)
	assert all.prev_before(at(2000, 1, 1, 0, 0))! == at(1999, 12, 31, 23, 59)
	assert all.next_after(at(2024, 2, 28, 23, 59))! == at(2024, 2, 29, 0, 0)
	assert all.next_after(at(2023, 2, 28, 23, 59))! == at(2023, 3, 1, 0, 0)
	assert all.prev_before(at(2023, 3, 1, 0, 0))! == at(2023, 2, 28, 23, 59)
	assert all.next_n(at(9999, 12, 31, 23, 57), 10)!.len == 2
	assert all.next_n(at(9999, 12, 31, 23, 59), 10)!.len == 0
	assert same(all.between(at(9999, 12, 31, 23, 58), at(9999, 12, 31, 23, 59), 10)!, [
		at(9999, 12, 31, 23, 58),
		at(9999, 12, 31, 23, 59),
	])
	assert all.between(at(1, 1, 1, 0, 0), at(1, 1, 1, 0, 0), 10)!.len == 1
	ny := must('0 0 1 1 *')
	assert ny.next_after(at(1, 1, 1, 0, 0))! == at(2, 1, 1, 0, 0)
	assert ny.next_after(at(9998, 1, 1, 0, 0))! == at(9999, 1, 1, 0, 0)
	if _ := ny.next_after(at(9999, 1, 1, 0, 0)) {
		assert false, 'expected an error'
	}
	if _ := ny.prev_before(at(1, 1, 1, 0, 0)) {
		assert false, 'expected an error'
	}
	assert ny.prev_before(at(9999, 1, 1, 0, 0))! == at(9998, 1, 1, 0, 0)
	assert ny.prev_before(at(1, 1, 2, 0, 0))! == at(1, 1, 1, 0, 0)
	nye := must('59 23 31 12 *')
	assert nye.next_after(at(1, 1, 1, 0, 0))! == at(1, 12, 31, 23, 59)
	assert nye.prev_before(at(9999, 12, 31, 23, 59))! == at(9998, 12, 31, 23, 59)
	assert nye.next_after(at(9998, 12, 31, 23, 59))! == at(9999, 12, 31, 23, 59)
	assert is_valid_datetime(at(1, 1, 1, 0, 0))
	assert is_valid_datetime(at(9999, 12, 31, 23, 59))
	assert !is_valid_datetime(at(0, 1, 1, 0, 0))
	assert !is_valid_datetime(at(10000, 1, 1, 0, 0))
	assert !is_valid_datetime(at(-1, 1, 1, 0, 0))
	assert !is_valid_datetime(at(2024, 0, 1, 0, 0))
	assert !is_valid_datetime(at(2024, 13, 1, 0, 0))
	assert !is_valid_datetime(at(2024, 1, 0, 0, 0))
	assert !is_valid_datetime(at(2024, 4, 31, 0, 0))
	assert !is_valid_datetime(at(2024, 1, 32, 0, 0))
	assert !is_valid_datetime(at(2024, 1, 1, 24, 0))
	assert !is_valid_datetime(at(2024, 1, 1, -1, 0))
	assert !is_valid_datetime(at(2024, 1, 1, 0, 60))
	assert !is_valid_datetime(at(2024, 1, 1, 0, -1))
	assert !is_valid_datetime(DateTime{})
}

fn test_weekday_anchor_dates() {
	// Known weekdays check the internal calendar arithmetic.
	known := [at(1, 1, 1, 0, 0), at(1582, 10, 15, 0, 0), at(1900, 1, 1, 0, 0), at(1970, 1, 1, 0, 0),
		at(2000, 1, 1, 0, 0), at(2000, 2, 29, 0, 0), at(2000, 3, 1, 0, 0), at(2024, 2, 29, 0, 0),
		at(2100, 3, 1, 0, 0), at(9999, 12, 31, 0, 0)]
	want := [1, 5, 1, 4, 6, 2, 3, 4, 1, 5]
	for i, d in known {
		assert weekday(d.year, d.month, d.day) == want[i], 'weekday ${i}'
	}
}

fn test_invalid_datetime_arguments_fail() {
	s := must('* * * * *')
	bad := at(2023, 2, 29, 0, 0)
	good := at(2023, 2, 28, 0, 0)
	if _ := s.matches(bad) {
		assert false, 'expected an error'
	}
	if _ := s.next_after(bad) {
		assert false, 'expected an error'
	}
	if _ := s.prev_before(bad) {
		assert false, 'expected an error'
	}
	if _ := s.next_n(bad, 1) {
		assert false, 'expected an error'
	}
	if _ := s.between(bad, good, 1) {
		assert false, 'expected an error'
	}
	if _ := s.between(good, bad, 1) {
		assert false, 'expected an error'
	}
	if _ := s.matches(DateTime{}) {
		assert false, 'expected an error'
	}
	assert s.matches(good)!
	assert s.next_after(good)! == at(2023, 2, 28, 0, 1)
}

fn test_result_limits() {
	s := must('* * * * *')
	z := at(2024, 1, 1, 0, 0)
	assert s.next_n(z, 0)!.len == 0
	assert s.next_n(z, 1)!.len == 1
	assert s.next_n(z, max_results_limit)!.len == max_results_limit
	if _ := s.next_n(z, max_results_limit + 1) {
		assert false, 'expected an error'
	}
	if _ := s.next_n(z, -1) {
		assert false, 'expected an error'
	}
	end := at(2025, 1, 1, 0, 0)
	assert s.between(z, end, 0)!.len == 0
	assert s.between(z, end, max_results_limit)!.len == max_results_limit
	if _ := s.between(z, end, max_results_limit + 1) {
		assert false, 'expected an error'
	}
	if _ := s.between(z, end, -1) {
		assert false, 'expected an error'
	}
	if _ := s.between(end, z, 1) {
		assert false, 'expected an error'
	}
	assert s.between(z, z, 5)!.len == 1
	assert same(s.between(z, at(2024, 1, 1, 0, 2), 10)!, [z, at(2024, 1, 1, 0, 1),
		at(2024, 1, 1, 0, 2)])
	assert same(s.between(z, at(2024, 1, 1, 0, 2), 2)!, [z, at(2024, 1, 1, 0, 1)])
	assert same(s.next_n(z, 2)!, [at(2024, 1, 1, 0, 1), at(2024, 1, 1, 0, 2)])
	h := must('30 * * * *')
	assert same(h.between(at(2024, 1, 1, 0, 30), at(2024, 1, 1, 1, 30), 10)!, [
		at(2024, 1, 1, 0, 30),
		at(2024, 1, 1, 1, 30),
	])
	assert same(h.between(at(2024, 1, 1, 0, 31), at(2024, 1, 1, 1, 29), 10)!, [])
}

fn test_returned_slices_are_independent() {
	s := must('0 * * * *')
	z := at(2024, 1, 1, 0, 0)
	mut a := s.next_n(z, 3)!
	a[0] = at(1, 1, 1, 1, 1)
	a << at(2, 2, 2, 2, 2)
	b := s.next_n(z, 3)!
	assert same(b, [at(2024, 1, 1, 1, 0), at(2024, 1, 1, 2, 0), at(2024, 1, 1, 3, 0)])
	mut c := s.between(z, at(2024, 1, 1, 2, 0), 5)!
	c[0] = at(3, 3, 3, 3, 3)
	assert s.between(z, at(2024, 1, 1, 2, 0), 5)![0] == z
	copy := s
	assert copy.next_after(z)! == s.next_after(z)!
	assert copy.min_mask == s.min_mask
}

fn test_zero_value_fails_closed() {
	z := Schedule{}
	d := at(2024, 1, 1, 0, 0)
	if _ := z.matches(d) {
		assert false, 'expected an error'
	} else {
		assert err.msg().starts_with('cron:')
	}
	if _ := z.next_after(d) {
		assert false, 'expected an error'
	} else {
		assert err.msg().starts_with('cron:')
	}
	if _ := z.prev_before(d) {
		assert false, 'expected an error'
	} else {
		assert err.msg().starts_with('cron:')
	}
	if _ := z.next_n(d, 1) {
		assert false, 'expected an error'
	} else {
		assert err.msg().starts_with('cron:')
	}
	if _ := z.next_n(d, 0) {
		assert false, 'expected an error'
	} else {
		assert err.msg().starts_with('cron:')
	}
	if _ := z.between(d, d, 1) {
		assert false, 'expected an error'
	} else {
		assert err.msg().starts_with('cron:')
	}
	assert !z.initialized
}

fn test_json_decode_fails_closed() {
	d := at(2024, 1, 1, 0, 0)
	for src in ['{}', '{"initialized":true}',
		'{"min_mask":1,"hour_mask":1,"dom_mask":2,"month_mask":2,"dow_mask":127,"dom_star":true,"dow_star":true,"initialized":true}',
		'{"min_mask":18446744073709551615,"initialized":true}'] {
		s := json2.decode[Schedule](src) or { Schedule{} }
		assert !s.initialized
		if _ := s.matches(d) {
			assert false, 'expected an error'
		}
		if _ := s.next_after(d) {
			assert false, 'expected an error'
		}
		if _ := s.prev_before(d) {
			assert false, 'expected an error'
		}
		if _ := s.next_n(d, 2) {
			assert false, 'expected an error'
		}
		if _ := s.between(d, d, 2) {
			assert false, 'expected an error'
		}
	}
	r := json2.decode[Schedule]('[1,2]') or { Schedule{} }
	assert !r.initialized
	decoded := json2.decode[Schedule]('{"initialized":true,"min_mask":1}')!
	assert !decoded.initialized && decoded.min_mask == 0
	t := json2.decode[DateTime]('{"year":2024,"month":2,"day":29,"hour":1,"minute":2}')!
	assert t == at(2024, 2, 29, 1, 2)
}

fn test_readme_example() {
	s := parse('*/15 9-17 * * mon-fri')!
	start := DateTime{
		year:   2024
		month:  3
		day:    15
		hour:   17
		minute: 50
	}
	next := s.next_after(start)!
	assert next == at(2024, 3, 18, 9, 0)
	assert s.prev_before(next)! == at(2024, 3, 15, 17, 45)
	assert s.matches(at(2024, 3, 15, 17, 45))!
	assert !s.matches(at(2024, 3, 16, 9, 0))!
}

// ---- independent brute-force oracle ----

struct Rng {
mut:
	s u64
}

fn (mut r Rng) next() u64 {
	r.s ^= r.s << 13
	r.s ^= r.s >> 7
	r.s ^= r.s << 17
	return r.s
}

fn (mut r Rng) below(n int) int {
	return int(r.next() % u64(n))
}

struct Gen {
mut:
	expr     string
	min      []bool = []bool{len: 60}
	hour     []bool = []bool{len: 24}
	dom      []bool = []bool{len: 32}
	month    []bool = []bool{len: 13}
	dow      []bool = []bool{len: 7}
	dom_star bool
	dow_star bool
}

fn gen_field(mut r Rng, lo int, hi int, allow_star bool, mut set []bool) string {
	count := 1 + r.below(3)
	mut parts := []string{}
	for _ in 0 .. count {
		kind := r.below(5)
		a := lo + r.below(hi - lo + 1)
		b := a + r.below(hi - a + 1)
		step := 1 + r.below(6)
		if kind == 0 && allow_star && count == 1 {
			parts << '*'
			for v in lo .. hi + 1 {
				set[v] = true
			}
		} else if kind == 1 && allow_star {
			parts << '*/${step}'
			for v := lo; v <= hi; v += step {
				set[v] = true
			}
		} else if kind == 3 || kind == 4 {
			parts << if kind == 3 { '${a}-${b}' } else { '${a}-${b}/${step}' }
			for v := a; v <= b; v += if kind == 3 { 1 } else { step } {
				set[v] = true
			}
		} else {
			parts << if hi == 6 && a == 0 && r.below(2) == 0 { '7' } else { a.str() }
			set[a] = true
		}
	}
	return parts.join(',')
}

fn gen_schedule(mut r Rng) Gen {
	mut g := Gen{}
	mut f := []string{}
	f << gen_field(mut r, 0, 59, false, mut g.min)
	f << gen_field(mut r, 0, 23, true, mut g.hour)
	f << gen_field(mut r, 1, 31, true, mut g.dom)
	f << gen_field(mut r, 1, 12, true, mut g.month)
	f << gen_field(mut r, 0, 6, true, mut g.dow)
	g.expr = f.join(' ')
	g.dom_star = f[2] == '*'
	g.dow_star = f[4] == '*'
	return g
}

fn fixed_feb29() Gen {
	// Hand-written sets keep this case independent of the parser.
	mut g := Gen{
		expr: '0,30 */6 29 2 *'
	}
	g.min[0], g.min[30] = true, true
	for h in [0, 6, 12, 18] {
		g.hour[h] = true
	}
	g.month[2], g.dom[29] = true, true
	for v in 0 .. 7 {
		g.dow[v] = true
	}
	g.dow_star = true
	return g
}

fn oracle_dim(y int, m int) int {
	if m == 2 {
		return if y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) { 29 } else { 28 }
	}
	return if m == 4 || m == 6 || m == 9 || m == 11 { 30 } else { 31 }
}

fn oracle_dow(y int, m int, d int) int {
	t := [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]!
	yy := if m < 3 { y - 1 } else { y }
	return (yy + yy / 4 - yy / 100 + yy / 400 + t[m - 1] + d) % 7
}

fn (g &Gen) hit(y int, mo int, d int, h int, mi int) bool {
	if !g.min[mi] || !g.hour[h] || !g.month[mo] {
		return false
	}
	wd := oracle_dow(y, mo, d)
	if !g.dom_star && !g.dow_star {
		return g.dom[d] || g.dow[wd]
	}
	return g.dom[d] && g.dow[wd]
}

fn brute(g &Gen, start DateTime, end DateTime) []DateTime {
	mut out := []DateTime{}
	mut y, mut mo, mut d, mut h, mut mi := start.year, start.month, start.day, start.hour, start.minute
	for {
		if g.hit(y, mo, d, h, mi) {
			out << at(y, mo, d, h, mi)
		}
		if ord(at(y, mo, d, h, mi)) >= ord(end) {
			break
		}
		mi++
		if mi == 60 {
			mi = 0
			h++
			if h == 24 {
				h = 0
				d++
				if d > oracle_dim(y, mo) {
					d = 1
					mo++
					if mo == 13 {
						mo = 1
						y++
					}
				}
			}
		}
	}
	return out
}

fn add_minutes(start DateTime, n int) DateTime {
	mut y, mut mo, mut d := start.year, start.month, start.day
	total := start.hour * 60 + start.minute + n
	mut days := total / 1440
	rem := total % 1440
	for days > 0 {
		d++
		if d > oracle_dim(y, mo) {
			d = 1
			mo++
			if mo == 13 {
				mo = 1
				y++
			}
		}
		days--
	}
	return at(y, mo, d, rem / 60, rem % 60)
}

// first_gt returns the index of the first element strictly after p.
fn first_gt(all []DateTime, p DateTime) int {
	mut lo := 0
	mut hi := all.len
	for lo < hi {
		mid := (lo + hi) / 2
		if ord(all[mid]) > ord(p) {
			hi = mid
		} else {
			lo = mid + 1
		}
	}
	return lo
}

fn check_against_oracle(mut r Rng, g Gen, start DateTime, end DateTime, span int) !int {
	s := parse(g.expr) or { panic('generated expression rejected') }
	all := brute(g, start, end)
	first := all[..if all.len < max_results_limit { all.len } else { max_results_limit }]
	assert same(s.between(start, end, max_results_limit)!, first), g.expr
	cut := if all.len < 7 { all.len } else { 7 }
	assert same(s.between(start, end, 7)!, all[..cut]), g.expr
	after_start := all[first_gt(all, start)..]
	want_n := after_start[..if after_start.len < 50 { after_start.len } else { 50 }]
	got_n := s.next_n(start, 50)!
	assert got_n.len >= want_n.len && same(got_n[..want_n.len], want_n), g.expr
	for _ in 0 .. 12 {
		offset := r.below(span)
		p := add_minutes(start, offset)
		assert s.matches(p)! == g.hit(p.year, p.month, p.day, p.hour, p.minute), g.expr
		i := first_gt(all, p)
		nxt := s.next_after(p) or { at(10000, 1, 1, 0, 0) }
		if i < all.len {
			assert eq(nxt, all[i]), '${g.expr} next after ${ord(p)}'
		} else {
			assert ord(nxt) > ord(end), '${g.expr} next tail'
		}
		prv := s.prev_before(p) or { at(0, 1, 1, 0, 0) }
		j := if i > 0 && ord(all[i - 1]) == ord(p) { i - 2 } else { i - 1 }
		if j >= 0 {
			assert eq(prv, all[j]), '${g.expr} prev before ${ord(p)}'
		} else {
			assert ord(prv) < ord(start), '${g.expr} prev head'
		}
		if ord(nxt) <= ord(end) {
			back := s.prev_before(nxt)!
			assert ord(back) < ord(nxt)
			assert eq(s.next_after(back)!, nxt), '${g.expr} inverse'
		}
	}
	return all.len
}

fn test_random_schedules_match_brute_force_oracle() {
	mut r := Rng{
		s: 0x9e3779b97f4a7c15
	}
	// Spans cross the 2100 non-leap century year and the 2000 leap year.
	spans := [
		[at(2099, 1, 1, 0, 0), at(2101, 12, 31, 23, 59)],
		[at(1999, 6, 1, 0, 0), at(2001, 5, 31, 23, 59)],
		[at(2023, 12, 25, 0, 0), at(2024, 3, 5, 23, 59)],
	]
	mut total := 0
	for si, sp in spans {
		minutes := [1576800, 1051200, 100000]![si]
		count := if si == 2 { 24 } else { 8 }
		for _ in 0 .. count {
			g := gen_schedule(mut r)
			total += check_against_oracle(mut r, g, sp[0], sp[1], minutes)!
		}
	}
	// A hand-written sparse leap-day schedule exercises the century skip.
	total += check_against_oracle(mut r, fixed_feb29(), at(2098, 1, 1, 0, 0), at(2102, 1, 1, 0, 0), 2000000)!
	assert total > 1000
	assert fixed_feb29().hit(2096, 2, 29, 6, 30)
}

fn test_valid_text_exact_boundaries() {
	// parse() would reject non-ASCII anyway, so probe the text gate directly.
	good := [0x09, 0x20, 0x41, 0x7e, 0xa1, 0xe9, 0x061b, 0x061d, 0x07ff, 0x0800, 0x167f, 0x1681,
		0x1fff, 0x200b, 0x200c, 0x200d, 0x2010, 0x2027, 0x2030, 0x205e, 0x2060, 0x2065, 0x206a,
		0x2fff, 0x3001, 0xd7ff, 0xe000, 0xfeff, 0xffff, 0x10000, 0x1f600, 0x10ffff]
	for cp in good {
		assert valid_text(utf8(cp)), 'should be valid ${cp}'
		assert valid_text('1 ' + utf8(cp) + ' 2'), 'embedded valid ${cp}'
	}
	mut bad := [0x00, 0x08, 0x0a, 0x0d, 0x1f, 0x7f, 0x80, 0x85, 0x9f, 0xa0, 0x061c, 0x1680, 0x200e,
		0x200f, 0x2028, 0x2029, 0x202a, 0x202e, 0x202f, 0x205f, 0x2066, 0x2067, 0x2068, 0x2069,
		0x3000, 0xd800, 0xdbff, 0xdc00, 0xdfff, 0x110000, 0x1fffff]
	for cp in 0x2000 .. 0x200b {
		bad << cp
	}
	for cp in bad {
		assert !valid_text(utf8(cp)), 'should be invalid ${cp}'
		assert !valid_text('1 ' + utf8(cp) + ' 2'), 'embedded invalid ${cp}'
	}
	// Overlong encodings at every length boundary, and the exact 2/3/4-byte edges.
	assert !valid_text(raw([u8(0xc0), 0x80])) && !valid_text(raw([u8(0xc1), 0xbf]))
	assert !valid_text(raw([u8(0xc2), 0x80])) // U+0080 is a C1 control
	assert valid_text(raw([u8(0xc2), 0xa1])) && valid_text(raw([u8(0xdf), 0xbf]))
	assert !valid_text(raw([u8(0xe0), 0x80, 0x80])) && !valid_text(raw([u8(0xe0), 0x9f, 0xbf]))
	assert valid_text(raw([u8(0xe0), 0xa0, 0x80]))
	assert !valid_text(raw([u8(0xf0), 0x80, 0x80, 0x80])) && !valid_text(raw([
		u8(0xf0),
		0x8f,
		0xbf,
		0xbf,
	]))
	assert !valid_text(raw([u8(0xf0), 0x8f, 0x80, 0x80])) && !valid_text(raw([
		u8(0xf0),
		0x80,
		0xbf,
		0xbf,
	]))
	assert valid_text(raw([u8(0xf0), 0x90, 0x80, 0x80])) && valid_text(raw([u8(0xf4), 0x8f, 0xbf,
		0xbf]))
	assert !valid_text(raw([u8(0xf4), 0x90, 0x80, 0x80])) && !valid_text(raw([
		u8(0xf5),
		0x80,
		0x80,
		0x80,
	]))
	// Truncated sequences at the end of input and continuation-byte checks.
	assert !valid_text(raw([u8(0xc3)])) && !valid_text(raw([u8(0xe2), 0x82]))
	assert !valid_text(raw([u8(0xf0), 0x9f, 0x98])) && !valid_text(raw([u8(0xe2), 0x82, 0x28]))
	assert !valid_text(raw([u8(0xf0), 0x9f, 0x98, 0x28])) && !valid_text(raw([
		u8(0xf0),
		0x9f,
		0x28,
		0x80,
	]))
	assert !valid_text(raw([u8(0xf0), 0x28, 0x80, 0x80])) && !valid_text(raw([
		u8(0xc3),
		0xc3,
	]))
	assert valid_text('') && valid_text('* * * * *')
}

fn test_misaligned_name_substrings_rejected() {
	// Every 3-letter window of the packed name tables that is not a name.
	months := 'janfebmaraprmayjunjulaugsepoctnovdec'
	for i in 0 .. months.len - 2 {
		w := months[i..i + 3]
		assert (i % 3 == 0) == !rejects('0 0 1 ${w} *'), 'month window ${w}'
		assert rejects('0 0 1 ${w.to_upper()}-dec *') || i % 3 == 0, 'month range ${w}'
	}
	days := 'sunmontuewedthufrisat'
	for i in 0 .. days.len - 2 {
		w := days[i..i + 3]
		assert (i % 3 == 0) == !rejects('0 0 * * ${w}'), 'weekday window ${w}'
	}
	assert rejects('0 0 * * jan') && rejects('0 0 1 mon *') && rejects('0 0 sun * *')
	assert rejects('0 0 1 jan- *') && rejects('0 0 1 -jan *') && rejects('0 0 1 ja *')
	assert rejects('0 0 1 janu *') && rejects('0 0 * * mond') && rejects('0 0 * * mo')
}
