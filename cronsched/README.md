# cronsched

Opt-in, zero-import 5-field cron schedules for proleptic Gregorian years 1..9999 at minute resolution, with no time zones.

```v
import ui2.cronsched

s := cronsched.parse('*/15 9-17 * * mon-fri')!
at := cronsched.DateTime{year: 2024, month: 3, day: 15, hour: 17, minute: 50}
next := s.next_after(at)! // 2024-03-18 09:00, the following Monday
assert next == cronsched.DateTime{year: 2024, month: 3, day: 18, hour: 9}
```

Fields are `minute hour day-of-month month day-of-week`, with values 0..59, 0..23, 1..31, 1..12, and 0..7, separated by runs of ASCII spaces or tabs; leading and trailing spaces and tabs are rejected, and the whole text is at most `max_expr_bytes` (256) bytes, strict UTF-8, with no other controls, bidi controls, or white space.

The nicknames `@yearly`, `@annually`, `@monthly`, `@weekly`, `@daily`, and `@hourly` are accepted in any ASCII case.

Items are comma separated and non-empty: `*`, `*/step`, `N`, `a-b`, or `a-b/step`; numbers have one or two digits, a step is 1..99 and may be larger than its range, signs are rejected, and `N/step` is rejected because dialects disagree on its meaning.

Month names `JAN..DEC` and weekday names `SUN..SAT` are ASCII case-insensitive; weekday `7` is Sunday, so `5-7` is Fri, Sat, Sun, while `7-x` with `x < 7` and `FRI-SUN` are rejected (use `FRI-7`).

Day rule: a field is a star only when its raw text is exactly `*` (not `*/1` or `1-31`); when neither day field is a star a date matches if either field does, otherwise both must match.

`next_after` and `prev_before` are strict and jump by year, month, day, hour, and minute rather than scanning, so for `0 0 29 2 *` the next match after 2096-02-29 00:00 is 2104-02-29 00:00, found in one call; they return an error when no match exists in 1..9999.

`next_n` and `between` return fresh slices of at most `count` and `limit` matches; a `count` or `limit` outside 0..`max_results_limit` (4096) returns an error, and `between` is inclusive on both ends and rejects `start > end`.

A zero-value or JSON-decoded `Schedule` is uninitialized and fails closed: every query returns an error.
