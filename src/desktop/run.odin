#+build linux

package desktop

import "core:fmt"
import "core:strings"
import "lekha:config"
import "lekha:sys"

@(private)
MAX_CONFIG_BYTES :: 64 * 1024

@(private)
CLI_Flags :: struct {
	system:  bool,
	dry_run: bool,
}

@(private)
parse_cli_flags :: proc(args: []string) -> (flags: CLI_Flags, bad_arg: string, ok: bool) {
	for arg in args {
		switch arg {
		case "--system":
			flags.system = true
		case "--dry-run":
			flags.dry_run = true
		case:
			return {}, arg, false
		}
	}
	return flags, "", true
}

@(private)
free_env :: proc(env: ^Env) {
	if env == nil {
		return
	}
	if env.distro_id != "" {
		delete(env.distro_id)
	}
	if env.home != "" {
		delete(env.home)
	}
	if env.exe_path != "" {
		delete(env.exe_path)
	}
	env^ = {}
}

@(private)
free_plan :: proc(p: ^Plan) {
	if p == nil {
		return
	}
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
			} else if len(v.argv) == 8 && v.argv[0] == "kwriteconfig6" && v.argv[7] != "--delete" {
				delete(v.argv)
			}
		case nil:
		}
	}
	delete(p.actions)
	delete(p.notes)
	p^ = {}
}

@(private)
desktop_name :: proc(d: Desktop) -> string {
	switch d {
	case .Gnome:
		return "GNOME"
	case .Kde:
		return "KDE"
	case .Other:
		return "Other"
	}
	return "Other"
}

@(private)
require_supported_session :: proc(env: Env) -> bool {
	if !env.wayland {
		fmt.eprintln("error: Lekha requires a Wayland session.")
		return false
	}
	if env.desktop != .Gnome && env.desktop != .Kde {
		fmt.eprintln("error: unsupported desktop environment (need GNOME or KDE).")
		return false
	}
	return true
}

@(private)
load_user_config :: proc() -> config.Config {
	dir, ok := sys.config_dir()
	if !ok {
		return config.DEFAULT
	}
	defer delete(dir)

	path, perr := strings.concatenate({dir, "/config.toml"})
	if perr != nil {
		fmt.eprintfln("warning: config path allocation failed: %v", perr)
		return config.DEFAULT
	}
	defer delete(path)

	data, rerr := sys.read_file(path, MAX_CONFIG_BYTES)
	if rerr != nil {
		if rerr != .Not_Exist {
			fmt.eprintfln("warning: could not read %s: %v", path, rerr)
		}
		return config.DEFAULT
	}
	defer delete(data)

	res := config.config_parse(string(data))
	for i in 0 ..< res.warning_count {
		w := res.warnings[i]
		if w.key != "" {
			fmt.eprintfln("warning: config %s: %s", w.key, w.reason)
		} else {
			fmt.eprintfln("warning: config: %s", w.reason)
		}
	}
	return res.config
}

// Entry point for `lekha setup [--system] [--dry-run]`.
run_setup :: proc(args: []string) -> int {
	flags, bad_arg, flags_ok := parse_cli_flags(args)
	if !flags_ok {
		fmt.eprintfln("error: unknown flag: %s", bad_arg)
		fmt.eprintln("usage: lekha setup [--system] [--dry-run]")
		return 1
	}

	env, env_ok := env_detect()
	if !env_ok {
		fmt.eprintln("error: failed to detect environment.")
		return 1
	}
	defer free_env(&env)

	if !require_supported_session(env) {
		return 1
	}

	cfg := load_user_config()
	plan: Plan
	defer free_plan(&plan)

	built := false
	switch env.desktop {
	case .Gnome:
		built = gnome_setup(env, cfg, flags.system, &plan)
	case .Kde:
		built = kde_setup(env, flags.system, &plan)
	case .Other:
		built = false
	}
	if !built {
		fmt.eprintln("error: failed to build setup plan.")
		return 1
	}

	if flags.dry_run {
		fmt.printfln("Setting up Lekha for %s (dry run)", desktop_name(env.desktop))
	} else {
		fmt.printfln("Setting up Lekha for %s", desktop_name(env.desktop))
	}
	if !plan_apply(&plan, flags.dry_run) {
		return 1
	}
	for note in plan.notes {
		fmt.println(note)
	}
	return 0
}

// Entry point for `lekha remove [--system] [--dry-run]`.
run_remove :: proc(args: []string) -> int {
	flags, bad_arg, flags_ok := parse_cli_flags(args)
	if !flags_ok {
		fmt.eprintfln("error: unknown flag: %s", bad_arg)
		fmt.eprintln("usage: lekha remove [--system] [--dry-run]")
		return 1
	}

	env, env_ok := env_detect()
	if !env_ok {
		fmt.eprintln("error: failed to detect environment.")
		return 1
	}
	defer free_env(&env)

	if !require_supported_session(env) {
		return 1
	}

	plan: Plan
	defer free_plan(&plan)

	built := false
	switch env.desktop {
	case .Gnome:
		built = gnome_remove(env, flags.system, &plan)
	case .Kde:
		built = kde_remove(env, flags.system, &plan)
	case .Other:
		built = false
	}
	if !built {
		fmt.eprintln("error: failed to build removal plan.")
		return 1
	}

	if flags.dry_run {
		fmt.printfln("Removing Lekha from %s (dry run)", desktop_name(env.desktop))
	} else {
		fmt.printfln("Removing Lekha from %s", desktop_name(env.desktop))
	}
	if !plan_apply(&plan, flags.dry_run) {
		return 1
	}
	for note in plan.notes {
		fmt.println(note)
	}
	return 0
}

// Entry point for `lekha doctor`; prints a ✓/✗ table and exits 1 if any check fails.
run_doctor :: proc(args: []string) -> int {
	if len(args) > 0 {
		fmt.eprintfln("error: unexpected argument: %s", args[0])
		fmt.eprintln("usage: lekha doctor")
		return 1
	}

	env, env_ok := env_detect()
	if !env_ok {
		fmt.eprintln("error: failed to detect environment.")
		return 1
	}
	defer free_env(&env)

	checks: [16]Check
	n := doctor_checks(env, checks[:])
	all_ok := true
	for c in checks[:n] {
		mark := "✓" if c.ok else "✗"
		fmt.printfln("%s %-28s %s", mark, c.name, c.detail)
		if !c.ok {
			all_ok = false
			if c.fix != "" {
				fmt.printfln("    fix: %s", c.fix)
			}
		}
	}
	return 0 if all_ok else 1
}
