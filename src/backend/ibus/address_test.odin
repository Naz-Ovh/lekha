#+build linux

package ibus

import "core:testing"

@(test)
test_address_from_file_sample :: proc(t: ^testing.T) {
	text := "# This file is created by ibus-daemon, please do not modify it.\n" +
		"IBUS_ADDRESS=unix:path=/run/user/1000/bus,guid=abc\n" +
		"IBUS_DAEMON_PID=1234\n"
	addr, ok := address_from_file(text)
	testing.expect(t, ok, "address found")
	testing.expect_value(t, addr, "unix:path=/run/user/1000/bus,guid=abc")
}

@(test)
test_address_from_file_crlf :: proc(t: ^testing.T) {
	text := "IBUS_ADDRESS=unix:abstract=/tmp/ibus\r\nIBUS_DAEMON_PID=42\r\n"
	addr, ok := address_from_file(text)
	testing.expect(t, ok, "CRLF address found")
	testing.expect_value(t, addr, "unix:abstract=/tmp/ibus")
}

@(test)
test_address_from_file_comments_only :: proc(t: ^testing.T) {
	text := "# IBUS_ADDRESS=unix:path=/fake\n#IBUS_ADDRESS=unix:path=/fake2\n"
	_, ok := address_from_file(text)
	testing.expect(t, !ok, "commented key is ignored")
}

@(test)
test_address_from_file_missing_key :: proc(t: ^testing.T) {
	text := "# comment\nIBUS_DAEMON_PID=1234\nOTHER=value\n"
	_, ok := address_from_file(text)
	testing.expect(t, !ok, "missing IBUS_ADDRESS gives false")
}

@(test)
test_address_from_file_empty_value :: proc(t: ^testing.T) {
	text := "IBUS_ADDRESS=\n"
	_, ok := address_from_file(text)
	testing.expect(t, !ok, "empty address gives false")
}
