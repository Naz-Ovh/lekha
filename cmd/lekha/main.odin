package main

import "core:fmt"
import "core:os"
import "lekha:backend/ibus"
import "lekha:desktop"

LEKHA_VERSION :: "0.1.0"

main :: proc() {
	if len(os.args) < 2 {
		print_usage()
		os.exit(1)
	}
	cmd := os.args[1]
	switch cmd {
	case "version":
		fmt.printfln("lekha %s", LEKHA_VERSION)
	case "licenses":
		print_licenses()
	case "ibus":
		os.exit(ibus.run())
	case "setup":
		os.exit(desktop.run_setup(os.args[2:]))
	case "remove":
		os.exit(desktop.run_remove(os.args[2:]))
	case "doctor":
		os.exit(desktop.run_doctor(os.args[2:]))
	case "kwin":
		fmt.eprintf("lekha %s: not implemented yet\n", cmd)
		os.exit(2)
	case:
		print_usage()
		os.exit(1)
	}
}

@(private)
print_usage :: proc() {
	lines := [?]string{
		"usage: lekha <command> [options]",
		"",
		"  lekha setup [--system] [--dry-run]  Register Lekha with the current desktop and enable the configured layouts. Each change is printed. --system installs system-wide with sudo. --dry-run prints the changes without applying them.",
		"  lekha remove [--system] [--dry-run]  Undo everything setup did.",
		"  lekha doctor  Check the session (it must be Wayland), the desktop, IBus or KWin, and the required libraries. For each problem it prints the exact fix command for apt, dnf, pacman or zypper.",
		"  lekha licenses  Print the licenses of Lekha and its bundled data.",
		"  lekha version  Print the version.",
		"  lekha ibus  Internal. ibus-daemon starts this to run the GNOME backend.",
		"  lekha kwin  Internal. KWin starts this to run the KDE backend.",
	}
	for line in lines {
		fmt.eprintln(line)
	}
}
