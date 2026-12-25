#+build linux

package ibus

import "core:testing"
import "lekha:engine/session"

@(test)
test_layout_for_engine :: proc(t: ^testing.T) {
	testing.expect_value(t, layout_for_engine("lekha-probhat"), session.Layout.Probhat)
	testing.expect_value(t, layout_for_engine("lekha-avro"), session.Layout.Avro)
	testing.expect_value(t, layout_for_engine("other"), session.Layout.Avro)
}

@(test)
test_translate_key_mods_and_release :: proc(t: ^testing.T) {
	k := translate_key('a', 0)
	testing.expect_value(t, k.keysym, u32('a'))
	testing.expect_value(t, k.mods, session.Mods{})
	testing.expect(t, k.pressed)

	all_mods := IBUS_SHIFT_MASK | IBUS_CONTROL_MASK | IBUS_MOD1_MASK | IBUS_MOD4_MASK | IBUS_MOD5_MASK
	k_all := translate_key('b', all_mods)
	testing.expect_value(t, k_all.mods, session.Mods{.Shift, .Ctrl, .Alt, .Super, .AltGr})
	testing.expect(t, k_all.pressed)

	k_super := translate_key('c', IBUS_SUPER_MASK | IBUS_RELEASE_MASK)
	testing.expect_value(t, k_super.mods, session.Mods{.Super})
	testing.expect(t, !k_super.pressed)
}
