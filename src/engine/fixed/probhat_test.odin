package fixed

import "core:testing"
import "lekha:engine/dict"

@(private)
open_probhat :: proc(t: ^testing.T) -> dict.Str_Map {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)
	return b.probhat
}

@(private)
expect_key :: proc(t: ^testing.T, m: dict.Str_Map, keysym: u32, altgr: bool, expected: string) {
	text, ok := probhat_lookup(m, keysym, altgr)
	testing.expectf(t, ok, "keysym=0x%x altgr=%v expected ok", keysym, altgr)
	testing.expectf(t, text == expected, "keysym=0x%x altgr=%v expected=%q got=%q", keysym, altgr, expected, text)
}

@(test)
test_probhat_acceptance :: proc(t: ^testing.T) {
	m := open_probhat(t)
	// Expected values read from data/riti/Probhat.json.
	expect_key(t, m, '0', false, "০")
	expect_key(t, m, 'a', false, "া")
	expect_key(t, m, 'A', false, "অ")
	expect_key(t, m, ';', false, ";")
	expect_key(t, m, 0xffb5, false, "৫")
	expect_key(t, m, '0', true, "৸")

	_, ok := probhat_lookup(m, 0xff51, false)
	testing.expect(t, !ok, "Left arrow must not map")
}

@(test)
test_probhat_punctuation_and_altgr :: proc(t: ^testing.T) {
	m := open_probhat(t)
	expect_key(t, m, '&', false, "ঞ")
	expect_key(t, m, '&', true, "৺")
	expect_key(t, m, '\\', false, "‌")
	expect_key(t, m, '`', false, "‍")
	expect_key(t, m, 'a', true, "ঌ")
	expect_key(t, m, 'A', true, "ৠ")
	expect_key(t, m, 'f', false, "ত")
	expect_key(t, m, 0xffab, false, "+")
	expect_key(t, m, 0xffae, false, ".")
	expect_key(t, m, 0xffaf, false, "/")
	expect_key(t, m, 0xffaa, false, "*")
	expect_key(t, m, 0xffad, false, "-")

	_, space_ok := probhat_lookup(m, ' ', false)
	testing.expect(t, !space_ok, "space must not map")
}

@(test)
test_probhat_missing_key :: proc(t: ^testing.T) {
	empty: dict.Str_Map
	_, ok := probhat_lookup(empty, 'a', false)
	testing.expect(t, !ok, "empty map must not match")
}
