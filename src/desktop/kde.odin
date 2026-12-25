#+build linux

package desktop

import "core:strings"

@(private)
KDE_DESKTOP_TEMPLATE :: #load("../../install/lekha-kwin.desktop.in", string)

@(private)
KDE_SYSTEM_DESKTOP_PATH :: "/usr/share/applications/lekha-kwin.desktop"

@(private)
KDE_USER_DESKTOP_REL :: "/.local/share/applications/lekha-kwin.desktop"

@(private, rodata)
KDE_DELETE_ARGV := [8]string{
	"kwriteconfig6",
	"--file",
	"kwinrc",
	"--group",
	"Wayland",
	"--key",
	"InputMethod",
	"--delete",
}

@(private, rodata)
KDE_RECONFIGURE_ARGV := [6]string{
	"dbus-send",
	"--session",
	"--type=method_call",
	"--dest=org.kde.KWin",
	"/KWin",
	"org.kde.KWin.reconfigure",
}

@(private, require_results)
kde_desktop_path :: proc(env: Env, system: bool) -> (path: string, sudo: bool, ok: bool) {
	if system {
		cloned, err := strings.clone(KDE_SYSTEM_DESKTOP_PATH)
		if err != nil {
			return "", false, false
		}
		return cloned, !env.is_root, true
	}
	if len(env.home) == 0 {
		return "", false, false
	}
	home := strings.trim_right(env.home, "/")
	joined, err := strings.concatenate({home, KDE_USER_DESKTOP_REL})
	if err != nil {
		return "", false, false
	}
	return joined, false, true
}

@(private, require_results)
kde_desktop_content :: proc(exe_path: string) -> (content: string, ok: bool) {
	rendered, was_alloc := strings.replace_all(KDE_DESKTOP_TEMPLATE, "@EXEC@", exe_path)
	if !was_alloc {
		return "", false
	}
	return rendered, true
}

@(private, require_results)
kde_set_argv :: proc(desktop_path: string) -> ([]string, bool) {
	argv, err := make([]string, 8)
	if err != nil {
		return nil, false
	}
	argv[0] = "kwriteconfig6"
	argv[1] = "--file"
	argv[2] = "kwinrc"
	argv[3] = "--group"
	argv[4] = "Wayland"
	argv[5] = "--key"
	argv[6] = "InputMethod"
	argv[7] = desktop_path
	return argv, true
}

// Appends KDE setup actions to p. Allocates Write_File.path/content and Run[1].argv; Run[2].argv is static.
kde_setup :: proc(env: Env, system: bool, p: ^Plan) -> bool {
	if p == nil || len(env.exe_path) == 0 {
		return false
	}
	path, sudo, path_ok := kde_desktop_path(env, system)
	if !path_ok {
		return false
	}
	content, content_ok := kde_desktop_content(env.exe_path)
	if !content_ok {
		delete(path)
		return false
	}
	set_argv, argv_ok := kde_set_argv(path)
	if !argv_ok {
		delete(content)
		delete(path)
		return false
	}

	start_len := len(p.actions)
	if _, err := append(&p.actions, Write_File{path = path, content = content, sudo = sudo}); err != nil {
		delete(set_argv)
		delete(content)
		delete(path)
		return false
	}
	if _, err := append(&p.actions, Run{argv = set_argv}); err != nil {
		resize(&p.actions, start_len)
		delete(set_argv)
		delete(content)
		delete(path)
		return false
	}
	if _, err := append(&p.actions, Run{argv = KDE_RECONFIGURE_ARGV[:]}); err != nil {
		resize(&p.actions, start_len)
		delete(set_argv)
		delete(content)
		delete(path)
		return false
	}
	return true
}

// Appends KDE removal actions to p. Allocates Remove_File.path; Run argvs are static.
kde_remove :: proc(env: Env, system: bool, p: ^Plan) -> bool {
	if p == nil {
		return false
	}
	path, sudo, path_ok := kde_desktop_path(env, system)
	if !path_ok {
		return false
	}

	start_len := len(p.actions)
	if _, err := append(&p.actions, Run{argv = KDE_DELETE_ARGV[:]}); err != nil {
		delete(path)
		return false
	}
	if _, err := append(&p.actions, Remove_File{path = path, sudo = sudo}); err != nil {
		resize(&p.actions, start_len)
		delete(path)
		return false
	}
	if _, err := append(&p.actions, Run{argv = KDE_RECONFIGURE_ARGV[:]}); err != nil {
		resize(&p.actions, start_len)
		delete(path)
		return false
	}
	return true
}
