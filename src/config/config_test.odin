package config

import "core:testing"

@(private)
test_has_warning :: proc(res: Parse_Result, key_fragment: string) -> bool {
	for i in 0 ..< res.warning_count {
		if res.warnings[i].key == key_fragment {
			return true
		}
	}
	return false
}

@(test)
test_config_empty_gives_default :: proc(t: ^testing.T) {
	res := config_parse("")
	testing.expect_value(t, res.config, DEFAULT)
	testing.expect_value(t, res.warning_count, 0)
}

@(test)
test_config_full_example :: proc(t: ^testing.T) {
	text := `
[layouts]
avro = false
probhat = true

[candidates]
orientation = "vertical"   # or "horizontal"
max_candidates = 5          # 1..10
show_english = false        # the raw roman candidate in the last position
autocorrect = false         # list the autocorrect match
remember_picks = false
`
	res := config_parse(text)
	testing.expect_value(t, res.warning_count, 0)
	testing.expect_value(t, res.config.avro, false)
	testing.expect_value(t, res.config.probhat, true)
	testing.expect_value(t, res.config.orientation, Orientation.Vertical)
	testing.expect_value(t, res.config.max_candidates, 5)
	testing.expect_value(t, res.config.show_english, false)
	testing.expect_value(t, res.config.autocorrect, false)
	testing.expect_value(t, res.config.remember_picks, false)
}

@(test)
test_config_max_candidates_out_of_range :: proc(t: ^testing.T) {
	res := config_parse("[candidates]\nmax_candidates = 99\n")
	testing.expect_value(t, res.config.max_candidates, 10)
	testing.expect_value(t, res.warning_count, 1)
	testing.expect(t, test_has_warning(res, "candidates.max_candidates"))
}

@(test)
test_config_unknown_orientation :: proc(t: ^testing.T) {
	res := config_parse("[candidates]\norientation = \"diagonal\"\n")
	testing.expect_value(t, res.config.orientation, Orientation.Horizontal)
	testing.expect_value(t, res.warning_count, 1)
	testing.expect(t, test_has_warning(res, "candidates.orientation"))
}

@(test)
test_config_broken_toml :: proc(t: ^testing.T) {
	res := config_parse("[layouts\navro = true\n")
	testing.expect_value(t, res.config, DEFAULT)
	testing.expect_value(t, res.warning_count, 1)
	testing.expect_value(t, res.warnings[0].key, "")
}

@(test)
test_config_wrong_type_and_unknown_key :: proc(t: ^testing.T) {
	res := config_parse("[layouts]\navro = \"yes\"\n[candidates]\nmax_candidates = 2\nunknown = 1\n")
	testing.expect_value(t, res.config.avro, true)
	testing.expect_value(t, res.config.max_candidates, 2)
	testing.expect_value(t, res.warning_count, 2)
	testing.expect(t, test_has_warning(res, "layouts.avro"))
	testing.expect(t, test_has_warning(res, "unknown"))
}
