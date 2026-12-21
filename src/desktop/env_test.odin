package desktop

import "core:testing"

@(test)
test_parse_os_release_families :: proc(t: ^testing.T) {
	ubuntu := `PRETTY_NAME="Ubuntu 24.04 LTS"
NAME="Ubuntu"
ID=ubuntu
ID_LIKE=debian
VERSION_ID="24.04"
`
	family, id := parse_os_release(ubuntu)
	testing.expect_value(t, family, Family.Debian)
	testing.expect_value(t, id, "ubuntu")

	fedora := `NAME="Fedora Linux"
ID=fedora
VERSION_ID=41
`
	family, id = parse_os_release(fedora)
	testing.expect_value(t, family, Family.Fedora)
	testing.expect_value(t, id, "fedora")

	pop := `NAME="Pop!_OS"
ID=pop
ID_LIKE="ubuntu debian"
`
	family, id = parse_os_release(pop)
	testing.expect_value(t, family, Family.Debian)
	testing.expect_value(t, id, "pop")

	unknown := `ID=gentoo
ID_LIKE="unknown distro"
`
	family, id = parse_os_release(unknown)
	testing.expect_value(t, family, Family.Unknown)
	testing.expect_value(t, id, "gentoo")

	suse := `ID=opensuse-tumbleweed
`
	family, _ = parse_os_release(suse)
	testing.expect_value(t, family, Family.Suse)
}

@(test)
test_parse_os_release_id_like_after_unknown_id :: proc(t: ^testing.T) {
	text := `ID=myos
ID_LIKE="ubuntu debian"
`
	family, id := parse_os_release(text)
	testing.expect_value(t, family, Family.Debian)
	testing.expect_value(t, id, "myos")
}

@(test)
test_parse_desktop :: proc(t: ^testing.T) {
	testing.expect_value(t, parse_desktop("ubuntu:GNOME"), Desktop.Gnome)
	testing.expect_value(t, parse_desktop("KDE"), Desktop.Kde)
	testing.expect_value(t, parse_desktop("Hyprland"), Desktop.Other)
	testing.expect_value(t, parse_desktop("gnome"), Desktop.Gnome)
	testing.expect_value(t, parse_desktop(""), Desktop.Other)
}
