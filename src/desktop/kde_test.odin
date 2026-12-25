#+build linux

package desktop

import "core:testing"

@(private)
free_kde_plan :: proc(p: ^Plan) {
	for a in p.actions {
		switch v in a {
		case Write_File:
			delete(v.path)
			delete(v.content)
		case Remove_File:
			delete(v.path)
		case Run:
			if len(v.argv) == 8 && v.argv[7] != "--delete" {
				delete(v.argv)
			}
		case nil:
		}
	}
	delete(p.actions)
	delete(p.notes)
}

@(private)
expect_argv :: proc(t: ^testing.T, got: []string, want: []string) {
	if !testing.expect_value(t, len(got), len(want)) {
		return
	}
	for i in 0 ..< len(want) {
		testing.expect_value(t, got[i], want[i])
	}
}

@(test)
test_kde_setup_user :: proc(t: ^testing.T) {
	env := Env{
		desktop  = .Kde,
		wayland  = true,
		home     = "/home/alice",
		exe_path = "/usr/local/bin/lekha",
		is_root  = false,
	}
	plan: Plan
	defer free_kde_plan(&plan)

	if !testing.expect_value(t, kde_setup(env, false, &plan), true) {
		return
	}
	if !testing.expect_value(t, len(plan.actions), 3) {
		return
	}

	want_path := "/home/alice/.local/share/applications/lekha-kwin.desktop"
	want_content :=
		"[Desktop Entry]\n" +
		"Type=Application\n" +
		"Name=Lekha\n" +
		"Comment=Bangla input method\n" +
		"Exec=/usr/local/bin/lekha kwin\n" +
		"NoDisplay=true\n" +
		"X-KDE-Wayland-VirtualKeyboard=true\n"

	w, w_ok := plan.actions[0].(Write_File)
	if testing.expect(t, w_ok, "action 0 should be Write_File") {
		testing.expect_value(t, w.path, want_path)
		testing.expect_value(t, w.content, want_content)
		testing.expect_value(t, w.sudo, false)
	}

	r1, r1_ok := plan.actions[1].(Run)
	if testing.expect(t, r1_ok, "action 1 should be Run") {
		expect_argv(
			t,
			r1.argv,
			[]string{
				"kwriteconfig6",
				"--file",
				"kwinrc",
				"--group",
				"Wayland",
				"--key",
				"InputMethod",
				want_path,
			},
		)
	}

	r2, r2_ok := plan.actions[2].(Run)
	if testing.expect(t, r2_ok, "action 2 should be Run") {
		expect_argv(
			t,
			r2.argv,
			[]string{
				"dbus-send",
				"--session",
				"--type=method_call",
				"--dest=org.kde.KWin",
				"/KWin",
				"org.kde.KWin.reconfigure",
			},
		)
	}
}

@(test)
test_kde_setup_system_and_root :: proc(t: ^testing.T) {
	env := Env{
		desktop  = .Kde,
		wayland  = true,
		home     = "",
		exe_path = "/opt/lekha/lekha",
		is_root  = false,
	}
	plan: Plan
	defer free_kde_plan(&plan)

	if !testing.expect_value(t, kde_setup(env, true, &plan), true) {
		return
	}
	if !testing.expect_value(t, len(plan.actions), 3) {
		return
	}

	want_path := "/usr/share/applications/lekha-kwin.desktop"
	w, w_ok := plan.actions[0].(Write_File)
	if testing.expect(t, w_ok, "action 0 should be Write_File") {
		testing.expect_value(t, w.path, want_path)
		testing.expect_value(t, w.sudo, true)
	}
	r1, r1_ok := plan.actions[1].(Run)
	if testing.expect(t, r1_ok, "action 1 should be Run") {
		expect_argv(
			t,
			r1.argv,
			[]string{
				"kwriteconfig6",
				"--file",
				"kwinrc",
				"--group",
				"Wayland",
				"--key",
				"InputMethod",
				want_path,
			},
		)
	}

	root_env := env
	root_env.is_root = true
	root_plan: Plan
	defer free_kde_plan(&root_plan)

	if !testing.expect_value(t, kde_setup(root_env, true, &root_plan), true) {
		return
	}
	if testing.expect_value(t, len(root_plan.actions), 3) {
		rw, rw_ok := root_plan.actions[0].(Write_File)
		if testing.expect(t, rw_ok, "root action 0 should be Write_File") {
			testing.expect_value(t, rw.path, want_path)
			testing.expect_value(t, rw.sudo, false)
		}
	}
}

@(test)
test_kde_setup_trailing_slash_home :: proc(t: ^testing.T) {
	env := Env{
		home     = "/home/alice/",
		exe_path = "/usr/bin/lekha",
	}
	plan: Plan
	defer free_kde_plan(&plan)

	if !testing.expect_value(t, kde_setup(env, false, &plan), true) {
		return
	}
	w, w_ok := plan.actions[0].(Write_File)
	if testing.expect(t, w_ok, "action 0 should be Write_File") {
		testing.expect_value(t, w.path, "/home/alice/.local/share/applications/lekha-kwin.desktop")
	}
}

@(test)
test_kde_remove_user_and_system :: proc(t: ^testing.T) {
	user_env := Env{
		home    = "/home/alice",
		is_root = false,
	}
	user_plan: Plan
	defer free_kde_plan(&user_plan)

	if !testing.expect_value(t, kde_remove(user_env, false, &user_plan), true) {
		return
	}
	if !testing.expect_value(t, len(user_plan.actions), 3) {
		return
	}

	r0, r0_ok := user_plan.actions[0].(Run)
	if testing.expect(t, r0_ok, "action 0 should be Run") {
		expect_argv(
			t,
			r0.argv,
			[]string{
				"kwriteconfig6",
				"--file",
				"kwinrc",
				"--group",
				"Wayland",
				"--key",
				"InputMethod",
				"--delete",
			},
		)
	}
	rm, rm_ok := user_plan.actions[1].(Remove_File)
	if testing.expect(t, rm_ok, "action 1 should be Remove_File") {
		testing.expect_value(t, rm.path, "/home/alice/.local/share/applications/lekha-kwin.desktop")
		testing.expect_value(t, rm.sudo, false)
	}
	r2, r2_ok := user_plan.actions[2].(Run)
	if testing.expect(t, r2_ok, "action 2 should be Run") {
		expect_argv(
			t,
			r2.argv,
			[]string{
				"dbus-send",
				"--session",
				"--type=method_call",
				"--dest=org.kde.KWin",
				"/KWin",
				"org.kde.KWin.reconfigure",
			},
		)
	}

	sys_plan: Plan
	defer free_kde_plan(&sys_plan)
	if !testing.expect_value(t, kde_remove(user_env, true, &sys_plan), true) {
		return
	}
	if testing.expect_value(t, len(sys_plan.actions), 3) {
		srm, srm_ok := sys_plan.actions[1].(Remove_File)
		if testing.expect(t, srm_ok, "system action 1 should be Remove_File") {
			testing.expect_value(t, srm.path, "/usr/share/applications/lekha-kwin.desktop")
			testing.expect_value(t, srm.sudo, true)
		}
	}

	root_env := Env{is_root = true}
	root_plan: Plan
	defer free_kde_plan(&root_plan)
	if !testing.expect_value(t, kde_remove(root_env, true, &root_plan), true) {
		return
	}
	if testing.expect_value(t, len(root_plan.actions), 3) {
		rrm, rrm_ok := root_plan.actions[1].(Remove_File)
		if testing.expect(t, rrm_ok, "root action 1 should be Remove_File") {
			testing.expect_value(t, rrm.path, "/usr/share/applications/lekha-kwin.desktop")
			testing.expect_value(t, rrm.sudo, false)
		}
	}
}

@(test)
test_kde_invalid_inputs :: proc(t: ^testing.T) {
	env := Env{
		home     = "/home/alice",
		exe_path = "/usr/bin/lekha",
	}
	plan: Plan
	defer free_kde_plan(&plan)

	testing.expect_value(t, kde_setup(env, false, nil), false)
	testing.expect_value(t, kde_remove(env, false, nil), false)

	no_home := Env{exe_path = "/usr/bin/lekha"}
	testing.expect_value(t, kde_setup(no_home, false, &plan), false)
	testing.expect_value(t, kde_remove(no_home, false, &plan), false)

	no_exe := Env{home = "/home/alice"}
	testing.expect_value(t, kde_setup(no_exe, false, &plan), false)
	testing.expect_value(t, kde_setup(no_exe, true, &plan), false)
	testing.expect_value(t, len(plan.actions), 0)
}
