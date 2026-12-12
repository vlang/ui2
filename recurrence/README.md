# `ui2.recurrence`

Opt-in recurring dates (`import ui2.recurrence`) for calendars, reminders and billing cycles, such as "every other Tuesday", "the last Friday of the month" or "the 31st, or the last day of shorter months". It has no imports and no global state, computes in integers on the proleptic Gregorian calendar from the year 1 to 9999, and reads no clock or time zone. It draws nothing.

```v
import ui2.recurrence

mut rent := recurrence.new_schedule(recurrence.Rule{
	start:     recurrence.date(2024, 1, 31)!
	freq:      .monthly_day
	month_day: 31
	month_end: .clamp
	count:     12
})!
first := rent.expand(recurrence.date(2024, 1, 1)!, recurrence.date(2024, 12, 31)!, 3)!
assert first[1] == recurrence.date(2024, 2, 29)! // Clamped to the end of February.
rent.add_exdate(first[1])!
next := rent.next_on_or_after(first[1])!
assert next.found && next.date == recurrence.date(2024, 3, 31)!
```

## Semantics

- **Rules**: `.daily` is every `interval` days. `.weekly` is the days set in `weekdays` (`mask_mon` to `mask_sun`, `mask_weekdays`, `mask_weekend`, `mask_all_days`) of every `interval`-th week, where a week begins on `week_start` (Monday by default). `.monthly_day` is day `month_day` of every `interval`-th month, and `.yearly_day` is day `month_day` of `month` every `interval`-th year. `.monthly_nth_weekday` and `.yearly_nth_weekday` take the `nth` `weekday` of the month instead, 1 to 5 or -1 for the last. Days, weeks, months and years are counted from the one that holds `start`. `start` is the first possible date, and it is a date of the schedule only when it fits the rule, while RFC 5545 makes DTSTART the first date and leaves a DTSTART that does not fit its rule undefined.
- **Short months**: with `month_end: .skip` (the default) a month without day `month_day` has no date, as in RFC 5545, so the 31st skips 30-day months and February 29 skips common years. With `.clamp` the last day of such a month is taken, so January 31 is followed by February 28 or 29 and then March 31. A month without a 5th `weekday` has no date.
- **End**: a rule sets `count` (1 to 100,000), or `until` together with `has_until`, or neither, which runs to 9999-12-31. `until` is inclusive and not before `start`. `count` counts the dates the rule generates before `exdates` are taken out, as RFC 5545 does with COUNT and EXDATE, so `count: 5` with one of those 5 dates excluded leaves 4. `exdates` holds up to 256 valid, distinct dates. `add_exdate` returns `false` for a date already excluded and `remove_exdate` for one that is not.
- **Queries**: `expand(from, to, limit)` returns up to `limit` (1 to 4,096) dates from `from` through `to` in ascending order. `next_on_or_after` returns `NextDate{}` (`found` is `false`) when no date is left. `occurs_on` gives the exact answer, `count` and `exdates` included.
- **Checks**: `new_schedule` refuses invalid dates, values out of range, unnamed enum values, `count` with `until`, and `until` without `has_until`. A field that the frequency does not use must keep its zero or default value. A date outside 1 to 9999 or one that does not exist (2023-02-29) is an error, and `Date.weekday` returns `.mon` for it. Failed calls change nothing, and errors never repeat the input. `Schedule{}` and a schedule decoded from JSON fail closed: `is_initialized` returns `false`, `exdates` returns no dates and every other call returns an error. Value copies are independent.
