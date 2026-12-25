#+build linux
package sys

import "core:os"
import "core:strings"
import "core:testing"

@(private)
watch_test_write :: proc(path: string, data: []byte) -> os.Error {
	f, err := os.open(path, {.Write, .Create, .Trunc}, os.perm(0o600))
	if err != nil {
		return err
	}
	_, werr := os.write(f, data)
	cerr := os.close(f)
	if werr != nil {
		return werr
	}
	return cerr
}

@(test)
test_watch_write_and_other_file :: proc(t: ^testing.T) {
	dir, ok := test_make_temp_dir(t)
	if !ok {
		return
	}
	defer {
		os.remove_all(dir)
		delete(dir)
	}

	w, wok := watch_open(dir, "config.toml")
	if !testing.expect(t, wok) {
		return
	}
	defer watch_close(&w)

	testing.expect(t, watch_fd(w) >= 0)
	testing.expect_value(t, watch_drain(&w), false)

	other_path, oerr := strings.concatenate({dir, "/other.toml"})
	if !testing.expect_value(t, oerr, nil) {
		return
	}
	defer delete(other_path)
	payload := []byte{'x'}
	testing.expect_value(t, watch_test_write(other_path, payload), nil)
	testing.expect_value(t, watch_drain(&w), false)

	path, cerr := strings.concatenate({dir, "/config.toml"})
	if !testing.expect_value(t, cerr, nil) {
		return
	}
	defer delete(path)
	testing.expect_value(t, watch_test_write(path, payload), nil)
	testing.expect_value(t, watch_drain(&w), true)
	testing.expect_value(t, watch_drain(&w), false)
}

@(test)
test_watch_atomic_replace :: proc(t: ^testing.T) {
	dir, ok := test_make_temp_dir(t)
	if !ok {
		return
	}
	defer {
		os.remove_all(dir)
		delete(dir)
	}

	w, wok := watch_open(dir, "config.toml")
	if !testing.expect(t, wok) {
		return
	}
	defer watch_close(&w)

	path, cerr := strings.concatenate({dir, "/config.toml"})
	if !testing.expect_value(t, cerr, nil) {
		return
	}
	defer delete(path)
	tmp, terr := strings.concatenate({dir, "/config.toml.tmp"})
	if !testing.expect_value(t, terr, nil) {
		return
	}
	defer delete(tmp)

	payload := []byte{'n', 'e', 'w'}
	testing.expect_value(t, watch_test_write(tmp, payload), nil)
	testing.expect_value(t, os.rename(tmp, path), nil)
	testing.expect_value(t, watch_drain(&w), true)
}

@(test)
test_watch_open_missing_dir :: proc(t: ^testing.T) {
	w, ok := watch_open("/tmp/lekha-missing-watch-dir", "config.toml")
	testing.expect_value(t, ok, false)
	testing.expect(t, watch_fd(w) < 0)
	watch_close(&w)
}
