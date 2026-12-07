#+build-project-name nv
#+build darwin, windows, linux:default
package nv

import "core:testing"

@(test)
test_log_local_time :: proc(t: ^testing.T) {
	testing.expect_value(t, log_days_from_civil(1970, 1, 1), 0)
	testing.expect_value(t, log_days_from_civil(1969, 12, 31), -1)
	testing.expect_value(t, log_days_from_civil(2000, 3, 1), 11017)
	testing.expect_value(t, log_days_from_civil(2026, 12, 7), 20794)
	off := log_local_offset_s(1_796_601_600) // 2026-12-07
	testing.expect(t, off >= -14 * 3600 && off <= 14 * 3600)
	testing.expect_value(t, off % 900, 0) // every zone is a whole quarter hour
}
