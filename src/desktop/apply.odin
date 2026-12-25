#+build linux

package desktop

import "core:fmt"
import "core:os"
import "core:strings"
import "lekha:sys"

@(private)
content_bytes :: proc(s: string) -> []byte {
	if len(s) == 0 {
		return nil
	}
	return raw_data(s)[:len(s)]
}

@(private)
run_cmd :: proc(argv: []string) -> bool {
	if len(argv) == 0 {
		fmt.eprintfln("error: empty command")
		return false
	}
	desc := os.Process_Desc{
		command = argv,
		stdin   = os.stdin,
		stdout  = os.stdout,
		stderr  = os.stderr,
	}
	proc_handle, start_err := os.process_start(desc)
	if start_err != nil {
		fmt.eprintfln("error: failed to start %s: %v", argv[0], start_err)
		return false
	}
	state, wait_err := os.process_wait(proc_handle)
	if wait_err != nil {
		fmt.eprintfln("error: failed waiting for %s: %v", argv[0], wait_err)
		return false
	}
	if !state.exited || !state.success || state.exit_code != 0 {
		fmt.eprintfln("error: %s exited with code %d", argv[0], state.exit_code)
		return false
	}
	return true
}

@(private)
bytes_equal :: proc(a, b: []byte) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i in 0 ..< len(a) {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

@(private)
apply_write_sudo :: proc(path: string, data: []byte) -> bool {
	if existing, rerr := sys.read_file(path, len(data) + 1); rerr == nil {
		defer delete(existing)
		if len(existing) == len(data) && bytes_equal(existing, data) {
			return true
		}
	}
	f, ferr := os.create_temp_file("", "lekha-install-*")
	if ferr != nil {
		fmt.eprintfln("error: create temp file for %s: %v", path, ferr)
		return false
	}
	tmp_path, clone_err := strings.clone(os.name(f))
	cerr := os.close(f)
	if clone_err != nil {
		fmt.eprintfln("error: clone temp file path for %s: %v", path, clone_err)
		return false
	}
	defer delete(tmp_path)
	defer {
		if rerr := os.remove(tmp_path); rerr != nil && rerr != .Not_Exist {
			fmt.eprintfln("warning: remove temp file %s: %v", tmp_path, rerr)
		}
	}
	if cerr != nil {
		fmt.eprintfln("error: close temp file %s: %v", tmp_path, cerr)
		return false
	}
	if werr := sys.write_atomic(tmp_path, data); werr != nil {
		fmt.eprintfln("error: write temp file %s: %v", tmp_path, werr)
		return false
	}
	argv := []string{"sudo", "install", "-D", "-m", "0644", tmp_path, path}
	return run_cmd(argv)
}

@(private)
apply_action :: proc(a: Action) -> bool {
	switch v in a {
	case Write_File:
		data := content_bytes(v.content)
		if v.sudo {
			return apply_write_sudo(v.path, data)
		}
		if err := sys.write_atomic(v.path, data); err != nil {
			fmt.eprintfln("error: write %s: %v", v.path, err)
			return false
		}
		return true
	case Remove_File:
		if v.sudo {
			argv := []string{"sudo", "rm", "-f", v.path}
			return run_cmd(argv)
		}
		err := os.remove(v.path)
		if err != nil && err != .Not_Exist {
			fmt.eprintfln("error: remove %s: %v", v.path, err)
			return false
		}
		return true
	case Run:
		return run_cmd(v.argv)
	case nil:
		return true
	}
	return true
}

// Prints and executes each action in p; stops at the first failure unless dry_run is true.
plan_apply :: proc(p: ^Plan, dry_run: bool) -> bool {
	if p == nil {
		return true
	}
	buf: [1024]byte
	for a in p.actions {
		fmt.printfln("→ %s", plan_describe(a, buf[:]))
		if dry_run {
			continue
		}
		if !apply_action(a) {
			return false
		}
	}
	return true
}
