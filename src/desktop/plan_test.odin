#+build linux

package desktop

import "core:os"
import "core:strings"
import "core:testing"
import "lekha:sys"

@(private)
make_plan_temp_dir :: proc(t: ^testing.T) -> (string, bool) {
	dir, err := os.make_directory_temp("", "lekha-plan-test-*", context.allocator)
	if !testing.expect_value(t, err, nil) {
		return "", false
	}
	return dir, true
}

@(test)
test_plan_describe :: proc(t: ^testing.T) {
	buf: [256]byte

	testing.expect_value(
		t,
		plan_describe(Write_File{path = "/tmp/a.xml", content = "x", sudo = false}, buf[:]),
		"write /tmp/a.xml",
	)
	testing.expect_value(
		t,
		plan_describe(Write_File{path = "/usr/share/a.xml", content = "x", sudo = true}, buf[:]),
		"sudo write /usr/share/a.xml",
	)
	testing.expect_value(
		t,
		plan_describe(Remove_File{path = "/tmp/a.xml", sudo = false}, buf[:]),
		"remove /tmp/a.xml",
	)
	testing.expect_value(
		t,
		plan_describe(Remove_File{path = "/usr/share/a.xml", sudo = true}, buf[:]),
		"sudo remove /usr/share/a.xml",
	)
	testing.expect_value(
		t,
		plan_describe(Run{argv = []string{"ibus", "restart"}}, buf[:]),
		"run ibus restart",
	)
	testing.expect_value(t, plan_describe(Run{}, buf[:]), "run")
	testing.expect_value(t, plan_describe(nil, buf[:]), "")

	small: [8]byte
	testing.expect_value(
		t,
		plan_describe(Write_File{path = "/tmp/a.xml", content = "x"}, small[:]),
		"write /t",
	)
}

@(test)
test_plan_apply_write_write_remove :: proc(t: ^testing.T) {
	dir, ok := make_plan_temp_dir(t)
	if !ok {
		return
	}
	defer {
		os.remove_all(dir)
		delete(dir)
	}

	p1, err1 := strings.concatenate({dir, "/one.txt"})
	if !testing.expect_value(t, err1, nil) {
		return
	}
	defer delete(p1)
	p2, err2 := strings.concatenate({dir, "/sub/two.txt"})
	if !testing.expect_value(t, err2, nil) {
		return
	}
	defer delete(p2)
	missing, err3 := strings.concatenate({dir, "/missing.txt"})
	if !testing.expect_value(t, err3, nil) {
		return
	}
	defer delete(missing)

	plan: Plan
	defer delete(plan.actions)
	defer delete(plan.notes)

	append(&plan.actions, Write_File{path = p1, content = "first"})
	append(&plan.actions, Write_File{path = p2, content = "second"})
	append(&plan.actions, Remove_File{path = p1})
	append(&plan.actions, Remove_File{path = missing})

	testing.expect_value(t, plan_apply(&plan, false), true)
	testing.expect(t, !os.exists(p1), "first file should have been removed")

	data, rerr := sys.read_file(p2, 64)
	if !testing.expect_value(t, rerr, nil) {
		return
	}
	defer delete(data)
	testing.expect_value(t, string(data), "second")
}

@(test)
test_plan_apply_dry_run :: proc(t: ^testing.T) {
	dir, ok := make_plan_temp_dir(t)
	if !ok {
		return
	}
	defer {
		os.remove_all(dir)
		delete(dir)
	}

	target, err := strings.concatenate({dir, "/keep.txt"})
	if !testing.expect_value(t, err, nil) {
		return
	}
	defer delete(target)

	plan: Plan
	defer delete(plan.actions)
	defer delete(plan.notes)

	append(&plan.actions, Write_File{path = target, content = "hello"})
	append(&plan.actions, Run{argv = []string{"false"}})
	append(&plan.actions, Remove_File{path = target})

	testing.expect_value(t, plan_apply(&plan, true), true)
	testing.expect(t, !os.exists(target), "dry run must not create files")
}

@(test)
test_plan_apply_stops_on_failure :: proc(t: ^testing.T) {
	dir, ok := make_plan_temp_dir(t)
	if !ok {
		return
	}
	defer {
		os.remove_all(dir)
		delete(dir)
	}

	before_path, err1 := strings.concatenate({dir, "/before.txt"})
	if !testing.expect_value(t, err1, nil) {
		return
	}
	defer delete(before_path)
	after_path, err2 := strings.concatenate({dir, "/after.txt"})
	if !testing.expect_value(t, err2, nil) {
		return
	}
	defer delete(after_path)

	plan: Plan
	defer delete(plan.actions)
	defer delete(plan.notes)

	append(&plan.actions, Write_File{path = before_path, content = "ok"})
	append(&plan.actions, Run{argv = []string{"false"}})
	append(&plan.actions, Write_File{path = after_path, content = "nope"})

	testing.expect_value(t, plan_apply(&plan, false), false)
	testing.expect(t, os.exists(before_path), "action before failure should have run")
	testing.expect(t, !os.exists(after_path), "action after failure must not run")
}

@(test)
test_plan_apply_sudo_write_skips_matching :: proc(t: ^testing.T) {
	dir, ok := make_plan_temp_dir(t)
	if !ok {
		return
	}
	defer {
		os.remove_all(dir)
		delete(dir)
	}

	target, err := strings.concatenate({dir, "/same.txt"})
	if !testing.expect_value(t, err, nil) {
		return
	}
	defer delete(target)

	testing.expect_value(t, sys.write_atomic(target, transmute([]byte)string("exact")), nil)

	plan: Plan
	defer delete(plan.actions)
	defer delete(plan.notes)

	append(&plan.actions, Write_File{path = target, content = "exact", sudo = true})
	testing.expect_value(t, plan_apply(&plan, false), true)
}
