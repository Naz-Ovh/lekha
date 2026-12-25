// Probhat key map.
package fixed

import "lekha:engine/dict"

// Longest key is "Key_BackSlash_AltGr" (19 bytes).
@(private)
PROBHAT_KEY_MAX :: 32

// Builds the Probhat lookup key in buf and returns it as a borrowed string.
@(private)
build_key :: proc(buf: []byte, keysym: u32, altgr: bool) -> (key: string, ok: bool) {
	key_first := byte(keysym)
	if keysym <= 0x7F && is_letter_or_digit(key_first) {
		n := copy(buf, "Key_")
		buf[n] = key_first
		n += 1
		suffix := "_Normal"
		if altgr {
			suffix = "_AltGr"
		}
		copy(buf[n:], suffix)
		n += len(suffix)
		return string(buf[:n]), true
	}

	if keysym <= 0x7F {
		name, is_punct := punctuation_name(key_first)
		if !is_punct {
			return "", false
		}
		n := copy(buf, "Key_")
		n += copy(buf[n:], name)
		suffix := "_Normal"
		if altgr {
			suffix = "_AltGr"
		}
		n += copy(buf[n:], suffix)
		return string(buf[:n]), true
	}

	name, is_pad := keypad_name(keysym)
	if !is_pad {
		return "", false
	}
	n := copy(buf, name)
	return string(buf[:n]), true
}

@(private)
is_letter_or_digit :: proc(c: byte) -> bool {
	return (c >= 'a' && c <= 'z') ||
		(c >= 'A' && c <= 'Z') ||
		(c >= '0' && c <= '9')
}

@(private)
punctuation_name :: proc(c: byte) -> (name: string, ok: bool) {
	switch c {
	case '&': return "Ampersand", true
	case '\'': return "Apostrophe", true
	case '*': return "Asterisk", true
	case '@': return "At", true
	case '\\': return "BackSlash", true
	case '|': return "Bar", true
	case '{': return "BraceLeft", true
	case '}': return "BraceRight", true
	case '[': return "BracketLeft", true
	case ']': return "BracketRight", true
	case '^': return "Circum", true
	case ':': return "Colon", true
	case ',': return "Comma", true
	case '$': return "Dollar", true
	case '=': return "Equals", true
	case '!': return "Exclaim", true
	case '`': return "Grave", true
	case '>': return "Greater", true
	case '#': return "Hash", true
	case '<': return "Less", true
	case '-': return "Minus", true
	case '(': return "ParenLeft", true
	case ')': return "ParenRight", true
	case '%': return "Percent", true
	case '.': return "Period", true
	case '+': return "Plus", true
	case '?': return "Question", true
	case '"': return "Quote", true
	case ';': return "Semicolon", true
	case '/': return "Slash", true
	case '~': return "Tilde", true
	case '_': return "UnderScore", true
	}
	return "", false
}

@(private)
keypad_name :: proc(keysym: u32) -> (name: string, ok: bool) {
	switch keysym {
	case 0xffb0: return "Num0", true
	case 0xffb1: return "Num1", true
	case 0xffb2: return "Num2", true
	case 0xffb3: return "Num3", true
	case 0xffb4: return "Num4", true
	case 0xffb5: return "Num5", true
	case 0xffb6: return "Num6", true
	case 0xffb7: return "Num7", true
	case 0xffb8: return "Num8", true
	case 0xffb9: return "Num9", true
	case 0xffab: return "NumAdd", true
	case 0xffae: return "NumDecimal", true
	case 0xffaf: return "NumDivide", true
	case 0xffaa: return "NumMultiply", true
	case 0xffad: return "NumSubtract", true
	}
	return "", false
}

// Maps one key press to its Probhat output text without allocating.
@(require_results)
probhat_lookup :: proc(m: dict.Str_Map, keysym: u32, altgr: bool) -> (text: string, ok: bool) {
	buf: [PROBHAT_KEY_MAX]byte
	key, key_ok := build_key(buf[:], keysym, altgr)
	if !key_ok {
		return "", false
	}
	idx, found := dict.str_map_find(m, key)
	if !found || dict.str_map_val_count(m, idx) == 0 {
		return "", false
	}
	return dict.str_map_val(m, idx, 0), true
}
