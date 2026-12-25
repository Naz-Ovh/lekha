package version

import "core:strings"
import "core:testing"

@(private)
is_digits :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i in 0 ..< len(s) {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

@(private)
is_pre_ident :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i in 0 ..< len(s) {
		c := s[i]
		ok := (c >= '0' && c <= '9') ||
			(c >= 'a' && c <= 'z') ||
			(c >= 'A' && c <= 'Z') ||
			c == '-'
		if !ok {
			return false
		}
	}
	return true
}

@(private)
is_valid_semver :: proc(s: string) -> bool {
	core_part := s
	pre_part := ""
	has_pre := false
	if dash := strings.index_byte(s, '-'); dash >= 0 {
		core_part = s[:dash]
		pre_part = s[dash + 1:]
		has_pre = true
	}

	d1 := strings.index_byte(core_part, '.')
	if d1 < 0 {
		return false
	}
	rest := core_part[d1 + 1:]
	d2 := strings.index_byte(rest, '.')
	if d2 < 0 {
		return false
	}
	if !is_digits(core_part[:d1]) || !is_digits(rest[:d2]) || !is_digits(rest[d2 + 1:]) {
		return false
	}
	if !has_pre {
		return true
	}

	channel := pre_part
	suffix := ""
	has_dot := false
	if dot := strings.index_byte(pre_part, '.'); dot >= 0 {
		channel = pre_part[:dot]
		suffix = pre_part[dot + 1:]
		has_dot = true
	}
	switch channel {
	case "alpha", "beta", "pre", "canary":
	case:
		return false
	}
	if has_dot && !is_pre_ident(suffix) {
		return false
	}
	return true
}

@(test)
test_version_current_is_semver :: proc(t: ^testing.T) {
	v := current()
	testing.expect(t, len(v) > 0, "version must not be empty")
	testing.expect_value(t, v, strings.trim_space(v))
	testing.expectf(t, is_valid_semver(v), "expected valid SemVer, got %q", v)
}

@(test)
test_semver_validation_cases :: proc(t: ^testing.T) {
	valid := []string{"0.1.0", "1.2.3", "0.1.0-alpha", "0.1.0-alpha.1", "0.1.0-beta.2", "0.1.0-pre.rc1", "0.1.0-canary.42"}
	for s in valid {
		testing.expectf(t, is_valid_semver(s), "expected valid: %q", s)
	}
	invalid := []string{"", "0.1", "0.1.0.4", "v0.1.0", "0.1.0-foo", "0.1.0-alpha.", "0.1.0-alpha.1.2"}
	for s in invalid {
		testing.expectf(t, !is_valid_semver(s), "expected invalid: %q", s)
	}
}
