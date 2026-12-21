package phonetic

import "core:testing"

@(test)
test_pattern_count :: proc(t: ^testing.T) {
	testing.expect_value(t, len(PATTERNS), 289)
}

@(test)
test_first_and_last_patterns :: proc(t: ^testing.T) {
	first := PATTERNS[0]
	testing.expect_value(t, first.find, "psh")
	testing.expect_value(t, first.default_replacement, "পশ")

	last := PATTERNS[len(PATTERNS) - 1]
	testing.expect_value(t, last.find, "`")
	testing.expect_value(t, last.default_replacement, "")
}

@(test)
test_x_pattern :: proc(t: ^testing.T) {
	x := Pattern{}
	found := false
	for p in PATTERNS {
		if p.find == "x" {
			x = p
			found = true
			break
		}
	}
	testing.expect(t, found, "missing x pattern")
	testing.expect_value(t, x.default_replacement, "ক্স")
	testing.expect_value(t, len(x.rules), 1)
	if len(x.rules) != 1 {
		return
	}
	rule := x.rules[0]
	testing.expect_value(t, rule.replace, "এক্স")
	testing.expect_value(t, len(rule.matches), 1)
	if len(rule.matches) != 1 {
		return
	}
	m := rule.matches[0]
	testing.expect_value(t, m.kind, .Prefix_Is)
	testing.expect_value(t, m.type, .Punctuation)
}
