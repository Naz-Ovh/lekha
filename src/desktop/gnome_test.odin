#+build linux

package desktop

import "core:strings"
import "core:testing"
import "lekha:config"
import "lekha:version"

@(private)
free_gnome_plan :: proc(p: ^Plan) {
	for a in p.actions {
		switch v in a {
		case Write_File:
			delete(v.path)
			delete(v.content)
		case Remove_File:
			delete(v.path)
		case Run:
			if len(v.argv) == 5 && v.argv[0] == "gsettings" {
				delete(v.argv[4])
				delete(v.argv)
			}
		case nil:
		}
	}
	delete(p.actions)
	delete(p.notes)
}

@(test)
test_parse_format_sources_round_trip :: proc(t: ^testing.T) {
	samples := [5]string{
		"@a(ss) []",
		"[('xkb', 'us')]",
		"[('xkb', 'us'), ('ibus', 'lekha-avro'), ('ibus', 'lekha-probhat')]",
		`[('xkb', "us'alt"), ('ibus', 'say "hi"')]`,
		"[ ( 'xkb' , 'us' ) , ( 'ibus' , 'lekha-avro' ) ]",
	}
	expected := [5]string{
		"@a(ss) []",
		"[('xkb', 'us')]",
		"[('xkb', 'us'), ('ibus', 'lekha-avro'), ('ibus', 'lekha-probhat')]",
		`[('xkb', "us'alt"), ('ibus', 'say "hi"')]`,
		"[('xkb', 'us'), ('ibus', 'lekha-avro')]",
	}

	parsed: [16][2]string
	buf: [512]byte
	for sample, i in samples {
		n, ok := parse_sources(sample, parsed[:])
		if !testing.expect(t, ok, "parse_sources should succeed") {
			continue
		}
		got := format_sources(parsed[:n], buf[:])
		testing.expect_value(t, got, expected[i])
	}

	empty_n, empty_ok := parse_sources("[]\n", parsed[:])
	testing.expect_value(t, empty_ok, true)
	testing.expect_value(t, empty_n, 0)
	testing.expect_value(t, format_sources(parsed[:empty_n], buf[:]), "@a(ss) []")
}

@(test)
test_parse_sources_invalid_and_bounds :: proc(t: ^testing.T) {
	bad := []string{
		"",
		"not a list",
		"[('xkb')]",
		"[('xkb', 'us')",
		"[('xkb', 'us'),]",
		"[('xkb', 'us')] trailing",
		"@a(ss) [] extra",
		"[('xkb', 'us]",
	}
	out: [4][2]string
	for s in bad {
		_, ok := parse_sources(s, out[:])
		testing.expect_value(t, ok, false)
	}

	small: [1][2]string
	_, ok := parse_sources("[('xkb', 'us'), ('ibus', 'lekha-avro')]", small[:])
	testing.expect_value(t, ok, false)
}

@(test)
test_gnome_setup_adds_and_writes_system_path :: proc(t: ^testing.T) {
	env := Env{
		desktop  = .Gnome,
		wayland  = true,
		home     = "/home/alice",
		exe_path = "/opt/lekha/lekha",
		is_root  = false,
	}
	cfg := config.Config{avro = true, probhat = false}

	// system = false still writes /usr/share/ibus/component/lekha.xml with sudo.
	plan: Plan
	defer free_gnome_plan(&plan)
	if !testing.expect_value(t, gnome_setup_with_sources(env, cfg, false, "[('xkb', 'us')]", &plan), true) {
		return
	}
	if !testing.expect_value(t, len(plan.actions), 3) {
		return
	}
	w, w_ok := plan.actions[0].(Write_File)
	if testing.expect(t, w_ok, "action 0 should be Write_File") {
		testing.expect_value(t, w.path, "/usr/share/ibus/component/lekha.xml")
		testing.expect_value(t, w.sudo, true)
		testing.expect(t, strings.contains(w.content, "<exec>/opt/lekha/lekha ibus</exec>"), "exec substituted")
		testing.expect(t, !strings.contains(w.content, "@EXEC@"), "no leftover exec placeholder")
		testing.expect(t, strings.contains(w.content, version.current()), "version substituted")
		testing.expect(t, !strings.contains(w.content, "@VERSION@"), "no leftover version placeholder")
	}
	r1, r1_ok := plan.actions[1].(Run)
	if testing.expect(t, r1_ok, "action 1 should be Run") {
		expect_argv(t, r1.argv, []string{"ibus", "restart"})
	}
	r2, r2_ok := plan.actions[2].(Run)
	if testing.expect(t, r2_ok, "action 2 should be Run") {
		expect_argv(
			t,
			r2.argv,
			[]string{
				"gsettings",
				"set",
				"org.gnome.desktop.input-sources",
				"sources",
				"[('xkb', 'us'), ('ibus', 'lekha-avro')]",
			},
		)
	}
	if testing.expect_value(t, len(plan.notes), 1) {
		testing.expect_value(t, plan.notes[0], "Switch layouts with Super+Space.")
	}

	// Root user sets sudo = false even with system = true.
	root_env := env
	root_env.is_root = true
	both := config.Config{avro = true, probhat = true}
	root_plan: Plan
	defer free_gnome_plan(&root_plan)
	if !testing.expect_value(t, gnome_setup_with_sources(root_env, both, true, "@a(ss) []", &root_plan), true) {
		return
	}
	if testing.expect_value(t, len(root_plan.actions), 3) {
		rw, rw_ok := root_plan.actions[0].(Write_File)
		if testing.expect(t, rw_ok, "root action 0 should be Write_File") {
			testing.expect_value(t, rw.path, "/usr/share/ibus/component/lekha.xml")
			testing.expect_value(t, rw.sudo, false)
		}
		rr2, rr2_ok := root_plan.actions[2].(Run)
		if testing.expect(t, rr2_ok, "root action 2 should be Run") {
			expect_argv(
				t,
				rr2.argv,
				[]string{
					"gsettings",
					"set",
					"org.gnome.desktop.input-sources",
					"sources",
					"[('ibus', 'lekha-avro'), ('ibus', 'lekha-probhat')]",
				},
			)
		}
	}
}

@(test)
test_gnome_setup_idempotent_and_drops_disabled :: proc(t: ^testing.T) {
	env := Env{exe_path = "/usr/bin/lekha", is_root = false}
	avro_only := config.Config{avro = true, probhat = false}

	// Already present: no gsettings set, no duplicates.
	idem_plan: Plan
	defer free_gnome_plan(&idem_plan)
	cur_ok := "[('xkb', 'us'), ('ibus', 'lekha-avro')]\n"
	if !testing.expect_value(t, gnome_setup_with_sources(env, avro_only, false, cur_ok, &idem_plan), true) {
		return
	}
	testing.expect_value(t, len(idem_plan.actions), 2)
	testing.expect_value(t, len(idem_plan.notes), 1)

	// Disables probhat, drops unknown lekha-legacy, deduplicates avro, preserves order of others.
	drop_plan: Plan
	defer free_gnome_plan(&drop_plan)
	cur_mixed := "[('xkb', 'us'), ('ibus', 'lekha-probhat'), ('ibus', 'lekha-avro'), ('ibus', 'lekha-legacy'), ('ibus', 'lekha-avro'), ('xkb', 'gb')]"
	if !testing.expect_value(t, gnome_setup_with_sources(env, avro_only, false, cur_mixed, &drop_plan), true) {
		return
	}
	if !testing.expect_value(t, len(drop_plan.actions), 3) {
		return
	}
	r2, r2_ok := drop_plan.actions[2].(Run)
	if testing.expect(t, r2_ok, "action 2 should be Run") {
		testing.expect_value(t, r2.argv[4], "[('xkb', 'us'), ('ibus', 'lekha-avro'), ('xkb', 'gb')]")
	}
}

@(test)
test_gnome_remove_drops_lekha_sources :: proc(t: ^testing.T) {
	env := Env{is_root = false}
	plan: Plan
	defer free_gnome_plan(&plan)

	cur := "[('xkb', 'us'), ('ibus', 'lekha-avro'), ('xkb', 'gb'), ('ibus', 'lekha-probhat')]"
	if !testing.expect_value(t, gnome_remove_with_sources(env, false, cur, &plan), true) {
		return
	}
	if !testing.expect_value(t, len(plan.actions), 3) {
		return
	}
	r0, r0_ok := plan.actions[0].(Run)
	if testing.expect(t, r0_ok, "action 0 should be Run") {
		expect_argv(
			t,
			r0.argv,
			[]string{
				"gsettings",
				"set",
				"org.gnome.desktop.input-sources",
				"sources",
				"[('xkb', 'us'), ('xkb', 'gb')]",
			},
		)
	}
	rm, rm_ok := plan.actions[1].(Remove_File)
	if testing.expect(t, rm_ok, "action 1 should be Remove_File") {
		testing.expect_value(t, rm.path, "/usr/share/ibus/component/lekha.xml")
		testing.expect_value(t, rm.sudo, true)
	}
	r2, r2_ok := plan.actions[2].(Run)
	if testing.expect(t, r2_ok, "action 2 should be Run") {
		expect_argv(t, r2.argv, []string{"ibus", "restart"})
	}

	// Removing the only source writes "@a(ss) []"; root has sudo = false.
	root_plan: Plan
	defer free_gnome_plan(&root_plan)
	if !testing.expect_value(t, gnome_remove_with_sources(Env{is_root = true}, true, "[('ibus', 'lekha-avro')]", &root_plan), true) {
		return
	}
	if testing.expect_value(t, len(root_plan.actions), 3) {
		rr0, rr0_ok := root_plan.actions[0].(Run)
		if testing.expect(t, rr0_ok, "root action 0 should be Run") {
			testing.expect_value(t, rr0.argv[4], "@a(ss) []")
		}
		rrm, rrm_ok := root_plan.actions[1].(Remove_File)
		if testing.expect(t, rrm_ok, "root action 1 should be Remove_File") {
			testing.expect_value(t, rrm.sudo, false)
		}
	}

	// No lekha-* sources: skips gsettings set.
	noop_plan: Plan
	defer free_gnome_plan(&noop_plan)
	if !testing.expect_value(t, gnome_remove_with_sources(env, false, "[('xkb', 'us')]", &noop_plan), true) {
		return
	}
	if testing.expect_value(t, len(noop_plan.actions), 2) {
		_, rm0_ok := noop_plan.actions[0].(Remove_File)
		testing.expect(t, rm0_ok, "action 0 should be Remove_File")
		_, r1_ok := noop_plan.actions[1].(Run)
		testing.expect(t, r1_ok, "action 1 should be Run")
	}
}

@(test)
test_gnome_invalid_inputs :: proc(t: ^testing.T) {
	env := Env{exe_path = "/usr/bin/lekha"}
	cfg := config.DEFAULT
	plan: Plan
	defer free_gnome_plan(&plan)

	testing.expect_value(t, gnome_setup_with_sources(env, cfg, false, "[]", nil), false)
	testing.expect_value(t, gnome_remove_with_sources(env, false, "[]", nil), false)
	testing.expect_value(t, gnome_setup_with_sources(Env{}, cfg, false, "[]", &plan), false)
	testing.expect_value(t, gnome_setup_with_sources(env, cfg, false, "bad", &plan), false)
	testing.expect_value(t, gnome_remove_with_sources(env, false, "bad", &plan), false)
	testing.expect_value(t, len(plan.actions), 0)
	testing.expect_value(t, len(plan.notes), 0)
}
