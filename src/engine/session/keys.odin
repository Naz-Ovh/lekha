// Keysym constants and character classification for session input handling.
package session

KEY_BACKSPACE :: 0xff08
KEY_TAB :: 0xff09
KEY_RETURN :: 0xff0d
KEY_ESCAPE :: 0xff1b
KEY_LEFT :: 0xff51
KEY_UP :: 0xff52
KEY_RIGHT :: 0xff53
KEY_DOWN :: 0xff54
KEY_KP_ENTER :: 0xff8d
KEY_SPACE :: 0x20

// Reports whether keysym is a standalone modifier or lock key that should not commit.
is_modifier_key :: proc(keysym: u32) -> bool {
	if keysym >= 0xffe1 && keysym <= 0xffee {
		return true
	}
	if keysym >= 0xfe01 && keysym <= 0xfe13 {
		return true
	}
	switch keysym {
	case 0xff7e, 0xff7f, 0xff14: // Mode_switch, Num_Lock, Scroll_Lock
		return true
	}
	return false
}

// Reports whether keysym is an Avro composing ASCII character.
is_composing_char :: proc(keysym: u32) -> bool {
	if keysym > 0x7f {
		return false
	}
	c := byte(keysym)
	if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') {
		return true
	}
	switch c {
	case '.', ',', ':', '^', '$', '`':
		return true
	}
	return false
}
