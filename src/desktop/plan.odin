#+build linux

package desktop

// Writes content to path, optionally using sudo.
Write_File :: struct {
	path:    string,
	content: string,
	sudo:    bool,
}

// Removes path, optionally using sudo; a missing file is not an error.
Remove_File :: struct {
	path: string,
	sudo: bool,
}

// Runs a command whose argv[0] is the executable; must exit 0.
Run :: struct {
	argv: []string,
}

// One desktop setup or removal action.
Action :: union {
	Write_File,
	Remove_File,
	Run,
}

// Ordered list of actions and user-facing notes to print after applying.
Plan :: struct {
	actions: [dynamic]Action,
	notes:   [dynamic]string,
}

@(private)
append_text :: proc(buf: []byte, pos: int, s: string) -> int {
	if pos >= len(buf) {
		return pos
	}
	return pos + copy(buf[pos:], s)
}

// Formats a single human-readable line describing a into buf without allocating.
plan_describe :: proc(a: Action, buf: []byte) -> string {
	n := 0
	switch v in a {
	case Write_File:
		if v.sudo {
			n = append_text(buf, n, "sudo write ")
		} else {
			n = append_text(buf, n, "write ")
		}
		n = append_text(buf, n, v.path)
	case Remove_File:
		if v.sudo {
			n = append_text(buf, n, "sudo remove ")
		} else {
			n = append_text(buf, n, "remove ")
		}
		n = append_text(buf, n, v.path)
	case Run:
		n = append_text(buf, n, "run")
		for arg in v.argv {
			n = append_text(buf, n, " ")
			n = append_text(buf, n, arg)
		}
	case nil:
		return ""
	}
	return string(buf[:n])
}
