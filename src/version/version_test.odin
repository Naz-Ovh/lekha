package version

import "core:strings"
import "core:testing"

@(private)
is_semver_triple :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	parts := 1
	digits := 0
	for i in 0 ..< len(s) {
		c := s[i]
		if c == '.' {
			if digits == 0 {
				return false
			}
			parts += 1
			digits = 0
			continue
		}
		if c < '0' || c > '9' {
			return false
		}
		digits += 1
	}
	return parts == 3 && digits > 0
}

@(test)
test_version_current_is_semver :: proc(t: ^testing.T) {
	v := current()
	testing.expect(t, len(v) > 0, "version must not be empty")
	testing.expect_value(t, v, strings.trim_space(v))
	testing.expectf(t, is_semver_triple(v), "expected MAJOR.MINOR.PATCH, got %q", v)
}
