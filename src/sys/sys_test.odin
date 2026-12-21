#+build linux
package sys

import "core:os"
import "core:strings"
import "core:testing"

@(private)
test_make_temp_dir :: proc(t: ^testing.T) -> (string, bool) {
	dir, err := os.make_directory_temp("/tmp", "lekha-sys-*", context.allocator)
	if err != nil {
		testing.expectf(t, false, "make_directory_temp failed: %s", os.error_string(err))
		return "", false
	}
	return dir, true
}

@(test)
test_write_atomic_round_trip :: proc(t: ^testing.T) {
	dir, ok := test_make_temp_dir(t)
	if !ok {
		return
	}
	defer {
		os.remove_all(dir)
		delete(dir)
	}

	path, cerr := strings.concatenate({dir, "/nested/picks.bin"})
	if cerr != nil {
		testing.fail(t)
		return
	}
	defer delete(path)

	data := []byte{0, 1, 2, 'l', 'e', 'k', 'h', 'a', 255, 0}
	werr := write_atomic(path, data)
	if !testing.expectf(t, werr == nil, "write_atomic failed: %s", os.error_string(werr)) {
		return
	}
	testing.expect_value(t, os.exists(path), true)
	tmp_path, terr := strings.concatenate({path, ".tmp"})
	if !testing.expect_value(t, terr, nil) {
		return
	}
	defer delete(tmp_path)
	testing.expect_value(t, os.exists(tmp_path), false)

	got, rerr := read_file(path, 1024)
	if !testing.expectf(t, rerr == nil, "read_file failed: %s", os.error_string(rerr)) {
		return
	}
	defer delete(got)
	testing.expect_value(t, len(got), len(data))
	for b, i in data {
		testing.expect_value(t, got[i], b)
	}

	too_big := make([]byte, len("hello world"))
	defer delete(too_big)
	copy(too_big, "hello world")
	werr = write_atomic(path, too_big)
	testing.expect_value(t, werr, nil)

	small, serr := read_file(path, len(too_big) - 1)
	testing.expect(t, serr != nil)
	if small != nil {
		delete(small)
	}

	exact, eerr := read_file(path, len(too_big))
	testing.expect_value(t, eerr, nil)
	testing.expect_value(t, string(exact), "hello world")
	delete(exact)

	empty, zerr := read_file(path, 0)
	testing.expect(t, zerr != nil)
	if empty != nil {
		delete(empty)
	}
}

@(test)
test_paths_xdg_and_home_fallback :: proc(t: ^testing.T) {
	saved: [3]struct {
		key:   string,
		value: string,
		found: bool,
	}
	saved[0].key = "HOME"
	saved[1].key = "XDG_DATA_HOME"
	saved[2].key = "XDG_CONFIG_HOME"
	for &s in saved {
		s.value, s.found = os.lookup_env(s.key, context.allocator)
	}
	defer {
		for &s in saved {
			if s.found {
				os.set_env(s.key, s.value)
			} else {
				os.unset_env(s.key)
			}
			delete(s.value, context.allocator)
		}
	}

	os.unset_env("XDG_DATA_HOME")
	os.unset_env("XDG_CONFIG_HOME")
	testing.expect_value(t, os.set_env("HOME", "/home/lekha-test"), nil)

	data, dok := data_dir()
	testing.expect_value(t, dok, true)
	testing.expect_value(t, data, "/home/lekha-test/.local/share/lekha")
	delete(data)

	conf, cok := config_dir()
	testing.expect_value(t, cok, true)
	testing.expect_value(t, conf, "/home/lekha-test/.config/lekha")
	delete(conf)

	testing.expect_value(t, os.set_env("XDG_DATA_HOME", "/data/base"), nil)
	testing.expect_value(t, os.set_env("XDG_CONFIG_HOME", "/conf/base"), nil)
	data, dok = data_dir()
	testing.expect_value(t, dok, true)
	testing.expect_value(t, data, "/data/base/lekha")
	delete(data)
	conf, cok = config_dir()
	testing.expect_value(t, cok, true)
	testing.expect_value(t, conf, "/conf/base/lekha")
	delete(conf)

	testing.expect_value(t, os.set_env("XDG_DATA_HOME", ""), nil)
	data, dok = data_dir()
	testing.expect_value(t, dok, true)
	testing.expect_value(t, data, "/home/lekha-test/.local/share/lekha")
	delete(data)

	os.unset_env("XDG_DATA_HOME")
	os.unset_env("HOME")
	missing, mok := data_dir()
	testing.expect_value(t, mok, false)
	testing.expect_value(t, missing, "")
}
