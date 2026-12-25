#+build linux

package desktop

import "core:testing"

@(test)
test_fix_commands_all_families :: proc(t: ^testing.T) {
	// IBus
	testing.expect_value(t, fix_command(.Ibus, .Debian), "sudo apt install ibus")
	testing.expect_value(t, fix_command(.Ibus, .Fedora), "sudo dnf install ibus")
	testing.expect_value(t, fix_command(.Ibus, .Arch), "sudo pacman -S ibus")
	testing.expect_value(t, fix_command(.Ibus, .Suse), "sudo zypper install ibus")
	testing.expect_value(t, fix_command(.Ibus, .Unknown), "(adapt to your distro) sudo apt install ibus")

	// Bangla font
	testing.expect_value(t, fix_command(.Bangla_Font, .Debian), "sudo apt install fonts-noto-core")
	testing.expect_value(t, fix_command(.Bangla_Font, .Fedora), "sudo dnf install google-noto-sans-bengali-fonts")
	testing.expect_value(t, fix_command(.Bangla_Font, .Arch), "sudo pacman -S noto-fonts")
	testing.expect_value(t, fix_command(.Bangla_Font, .Suse), "sudo zypper install google-noto-sans-bengali-fonts")
	testing.expect_value(t, fix_command(.Bangla_Font, .Unknown), "(adapt to your distro) sudo apt install fonts-noto-core")

	// HarfBuzz / FreeType / fontconfig / xkbcommon
	testing.expect_value(t, fix_command(.Kde_Libs, .Debian), "sudo apt install libharfbuzz0b libfreetype6 libfontconfig1 libxkbcommon0")
	testing.expect_value(t, fix_command(.Kde_Libs, .Fedora), "sudo dnf install harfbuzz freetype fontconfig libxkbcommon")
	testing.expect_value(t, fix_command(.Kde_Libs, .Arch), "sudo pacman -S harfbuzz freetype2 fontconfig libxkbcommon")
	testing.expect_value(t, fix_command(.Kde_Libs, .Suse), "sudo zypper install libharfbuzz0 libfreetype6 libfontconfig1 libxkbcommon0")
	testing.expect_value(t, fix_command(.Kde_Libs, .Unknown), "(adapt to your distro) sudo apt install libharfbuzz0b libfreetype6 libfontconfig1 libxkbcommon0")
}

@(test)
test_parse_cli_flags :: proc(t: ^testing.T) {
	f0, bad0, ok0 := parse_cli_flags({})
	testing.expect_value(t, ok0, true)
	testing.expect_value(t, bad0, "")
	testing.expect_value(t, f0.system, false)
	testing.expect_value(t, f0.dry_run, false)

	f1, bad1, ok1 := parse_cli_flags({"--system"})
	testing.expect_value(t, ok1, true)
	testing.expect_value(t, bad1, "")
	testing.expect_value(t, f1.system, true)
	testing.expect_value(t, f1.dry_run, false)

	f2, bad2, ok2 := parse_cli_flags({"--dry-run"})
	testing.expect_value(t, ok2, true)
	testing.expect_value(t, bad2, "")
	testing.expect_value(t, f2.system, false)
	testing.expect_value(t, f2.dry_run, true)

	f3, _, ok3 := parse_cli_flags({"--system", "--dry-run"})
	testing.expect_value(t, ok3, true)
	testing.expect_value(t, f3.system, true)
	testing.expect_value(t, f3.dry_run, true)

	_, bad4, ok4 := parse_cli_flags({"--unknown"})
	testing.expect_value(t, ok4, false)
	testing.expect_value(t, bad4, "--unknown")

	_, bad5, ok5 := parse_cli_flags({"--dry-run", "extra"})
	testing.expect_value(t, ok5, false)
	testing.expect_value(t, bad5, "extra")
}

@(test)
test_pure_session_and_desktop_checks :: proc(t: ^testing.T) {
	w_ok := check_wayland(Env{wayland = true})
	testing.expect_value(t, w_ok.ok, true)
	testing.expect_value(t, w_ok.fix, "")

	w_bad := check_wayland(Env{wayland = false})
	testing.expect_value(t, w_bad.ok, false)
	testing.expect_value(t, w_bad.fix, "")

	d_gnome := check_desktop(Env{desktop = .Gnome})
	testing.expect_value(t, d_gnome.ok, true)
	testing.expect_value(t, d_gnome.detail, "GNOME")

	d_kde := check_desktop(Env{desktop = .Kde})
	testing.expect_value(t, d_kde.ok, true)
	testing.expect_value(t, d_kde.detail, "KDE")

	d_other := check_desktop(Env{desktop = .Other})
	testing.expect_value(t, d_other.ok, false)
}

@(test)
test_kde_input_method_ok :: proc(t: ^testing.T) {
	testing.expect_value(t, kde_input_method_ok("/home/u/.local/share/applications/lekha-kwin.desktop\n"), true)
	testing.expect_value(t, kde_input_method_ok("/usr/share/applications/lekha-kwin.desktop"), true)
	testing.expect_value(t, kde_input_method_ok("/usr/share/applications/other.desktop\n"), false)
	testing.expect_value(t, kde_input_method_ok(""), false)
	testing.expect_value(t, kde_input_method_ok("  \n"), false)
}

@(test)
test_doctor_checks_short_buffers :: proc(t: ^testing.T) {
	env := Env{family = .Debian, desktop = .Other, wayland = true}

	empty: [0]Check
	testing.expect_value(t, doctor_checks(env, empty[:]), 0)

	one: [1]Check
	n1 := doctor_checks(env, one[:])
	testing.expect_value(t, n1, 1)
	testing.expect_value(t, one[0].name, "Wayland session")
	testing.expect_value(t, one[0].ok, true)

	two: [2]Check
	n2 := doctor_checks(env, two[:])
	testing.expect_value(t, n2, 2)
	testing.expect_value(t, two[1].name, "Desktop environment")
	testing.expect_value(t, two[1].ok, false)
}
