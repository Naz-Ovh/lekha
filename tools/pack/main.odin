// Builds Lekha release packages (.deb, .rpm, .pkg.tar.zst, install.sh)
// into build/pkg/ using onaz:pack/core primitives.
package main

import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:sort"
import "core:strings"
import "onaz:pack"
import core "onaz:pack/core"
import "lekha:version"

@(private)
PKG_ID :: "lekha"
@(private)
PKG_SUMMARY :: "Bangla input method for Wayland"
@(private)
PKG_DESCRIPTION :: "Lekha is a fast, low-memory Bangla input method for Linux (Wayland)\nsupporting Avro Phonetic and Probhat keyboard layouts."
@(private)
PKG_MAINTAINER :: "Lekha contributors <https://github.com/lekha-im/lekha>"
@(private)
PKG_HOMEPAGE :: "https://github.com/lekha-im/lekha"
@(private)
PKG_LICENSE :: "zlib"
@(private)
DEFAULT_BIN_PATH :: "build/lekha"
@(private)
DEFAULT_OUT_DIR :: "build/pkg"
@(private)
INSTALL_BIN_PATH :: "/usr/bin/lekha"
@(private)
POST_INSTALL_CMD :: `lekha_setup_ok=0
if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && [ -x /usr/bin/lekha ]; then
	uid=$(id -u "$SUDO_USER" 2>/dev/null || true)
	if [ -n "$uid" ] && [ -S "/run/user/$uid/bus" ]; then
		if command -v runuser >/dev/null 2>&1; then
			runuser -u "$SUDO_USER" -- env \
				"XDG_RUNTIME_DIR=/run/user/$uid" \
				"DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus" \
				sh -c '
if command -v systemctl >/dev/null 2>&1; then
	while IFS= read -r kv; do
		case "$kv" in
			WAYLAND_DISPLAY=*|XDG_SESSION_TYPE=*|XDG_CURRENT_DESKTOP=*) export "$kv" ;;
		esac
	done <<EOF
$(systemctl --user show-environment 2>/dev/null || true)
EOF
fi
/usr/bin/lekha setup
' && lekha_setup_ok=1 || true
		fi
	fi
fi
if [ "$lekha_setup_ok" -eq 1 ]; then
	printf '%s\n' 'Lekha has been enabled. Switch layouts with Super+Space.'
else
	printf '%s\n' 'Run lekha setup to enable Lekha.'
fi
`
@(private)
IBUS_XML_TEMPLATE :: "install/lekha.xml.in"
@(private)
KWIN_DESKTOP_TEMPLATE :: "install/lekha-kwin.desktop.in"
@(private)
LICENSE_PATH :: "LICENSE"
@(private)
NOTICE_PATH :: "data/NOTICE"
@(private)
MANIFEST_FILE :: "linux-manifest.json"
@(private)
ARCH_INSTALL_SCRIPT :: "post_install() {\n" + POST_INSTALL_CMD + "}\n\npost_upgrade() {\n\tpost_install\n}\n"

@(private)
Pack_Args :: struct {
	bin_path: string,
	out_dir:  string,
}

@(private)
Payload :: struct {
	tree:  []core.Tree_Entry,
	files: []core.File_Entry,
	glibc: string,
	arch:  string,
	ver:   string,
	mtime: u64,
}

@(private)
Rpm_Type :: enum u32 {
	INT16        = 3,
	INT32        = 4,
	STRING       = 6,
	BIN          = 7,
	STRING_ARRAY = 8,
	I18NSTRING   = 9,
}

@(private)
Rpm_Tag_Entry :: struct {
	tag:   u32,
	kind:  Rpm_Type,
	count: u32,
	raw:   []u8,
	align: int,
}

@(private)
Rpm_Header :: struct {
	entries: [dynamic]Rpm_Tag_Entry,
}

main :: proc() {
	defer free_all(context.temp_allocator)
	args, ok := parse_args()
	if !ok {
		os.exit(2)
	}
	ver := resolve_version()
	defer delete(ver)
	p, perr := load_payload(args.bin_path, ver)
	if perr != .None {
		fmt.eprintfln("pack: failed to load payload: %v", perr)
		os.exit(1)
	}
	defer core.tree_destroy(p.tree, context.allocator)
	defer delete(p.files, context.allocator)
	defer delete(p.glibc, context.allocator)

	out_dir := strings.trim_right(args.out_dir, "/\\")
	if !build_all(p, out_dir) {
		os.exit(1)
	}
}

@(private, require_results)
parse_args :: proc() -> (args: Pack_Args, ok: bool) {
	args.bin_path = DEFAULT_BIN_PATH
	args.out_dir = DEFAULT_OUT_DIR
	for arg in os.args[1:] {
		if strings.has_prefix(arg, "-bin:") {
			val := arg[len("-bin:"):]
			if len(val) == 0 {
				fmt.eprintln("pack: empty -bin path")
				return {}, false
			}
			args.bin_path = val
		} else if strings.has_prefix(arg, "-out:") {
			val := arg[len("-out:"):]
			if len(val) == 0 {
				fmt.eprintln("pack: empty -out path")
				return {}, false
			}
			args.out_dir = val
		} else {
			fmt.eprintfln("pack: unknown argument: %s", arg)
			return {}, false
		}
	}
	return args, true
}

@(private, require_results)
resolve_version :: proc() -> string {
	val, found := os.lookup_env("LEKHA_VERSION", context.allocator)
	if found && len(val) > 0 {
		return val
	}
	if found {
		delete(val)
	}
	cloned, _ := strings.clone(version.current(), context.allocator)
	return cloned
}

@(private, require_results)
load_payload :: proc(bin_path, ver: string) -> (p: Payload, err: core.Error) {
	bin_data := read_required_file(bin_path, context.allocator) or_return
	xml_tpl := read_required_file(IBUS_XML_TEMPLATE, context.temp_allocator) or_return
	desk_tpl := read_required_file(KWIN_DESKTOP_TEMPLATE, context.temp_allocator) or_return
	lic_data := read_required_file(LICENSE_PATH, context.allocator) or_return
	notice_data := read_required_file(NOTICE_PATH, context.allocator) or_return

	xml_with_exec, _ := strings.replace_all(string(xml_tpl), "@EXEC@", INSTALL_BIN_PATH, context.temp_allocator)
	xml_str, _ := strings.replace_all(xml_with_exec, "@VERSION@", ver, context.allocator)
	desk_str, _ := strings.replace_all(string(desk_tpl), "@EXEC@", INSTALL_BIN_PATH, context.allocator)
	xml_bytes := transmute([]u8)xml_str
	desk_bytes := transmute([]u8)desk_str

	raw_items := [5]core.Tree_Entry{
		{path = "usr/bin/lekha", mode = 0o755, data = bin_data, owns_data = true},
		{path = "usr/share/ibus/component/lekha.xml", mode = 0o644, data = xml_bytes, owns_data = true},
		{path = "usr/share/applications/lekha-kwin.desktop", mode = 0o644, data = desk_bytes, owns_data = true},
		{path = "usr/share/licenses/lekha/LICENSE", mode = 0o644, data = lic_data, owns_data = true},
		{path = "usr/share/licenses/lekha/NOTICE", mode = 0o644, data = notice_data, owns_data = true},
	}

	tree := build_sorted_tree(raw_items[:]) or_return
	files, ferr := make([]core.File_Entry, 1, context.allocator)
	if ferr != nil {
		core.tree_destroy(tree, context.allocator)
		return {}, .Alloc_Failed
	}
	files[0] = core.File_Entry{rel_path = "usr/bin/lekha", data = bin_data, part = "app", executable = true}
	glibc, gerr := core.glibc_floor_or_empty(files, context.allocator)
	if gerr != .None {
		delete(files, context.allocator)
		core.tree_destroy(tree, context.allocator)
		return {}, gerr
	}
	return Payload{
		tree = tree,
		files = files,
		glibc = glibc,
		arch = pack.host_arch(),
		ver = ver,
		mtime = core.DEFAULT_MTIME,
	}, .None
}

@(private, require_results)
read_required_file :: proc(path: string, allocator := context.allocator) -> ([]u8, core.Error) {
	data, err := os.read_entire_file(path, allocator)
	if err != nil {
		fmt.eprintfln("pack: cannot read %s: %v", path, err)
		return nil, .Io_Failed
	}
	return data, .None
}

@(private, require_results)
build_sorted_tree :: proc(items: []core.Tree_Entry) -> ([]core.Tree_Entry, core.Error) {
	list, aerr := make([dynamic]core.Tree_Entry, 0, len(items) + 12, context.allocator)
	if aerr != nil {
		return nil, .Alloc_Failed
	}
	seen := make(map[string]bool, 16, context.temp_allocator)
	for item in items {
		owned_path, cerr := strings.clone(item.path, context.allocator)
		if cerr != nil {
			core.tree_destroy(list[:], context.allocator)
			return nil, .Alloc_Failed
		}
		entry := item
		entry.path = owned_path
		append(&list, entry)
		for i in 0 ..< len(item.path) {
			if item.path[i] == '/' && i > 0 {
				sub := item.path[:i]
				if sub not_in seen {
					seen[sub] = true
					dir_path, derr := strings.clone(sub, context.allocator)
					if derr != nil {
						core.tree_destroy(list[:], context.allocator)
						return nil, .Alloc_Failed
					}
					append(&list, core.Tree_Entry{path = dir_path, mode = 0o755, is_dir = true})
				}
			}
		}
	}
	sort.quick_sort_proc(list[:], proc(a, b: core.Tree_Entry) -> int {
		return strings.compare(a.path, b.path)
	})
	return list[:], .None
}

@(private, require_results)
build_all :: proc(p: Payload, out_dir: string) -> bool {
	if err := build_deb(p, out_dir); err != .None {
		fmt.eprintfln("pack: deb failed: %v", err)
		return false
	}
	if err := build_rpm(p, out_dir); err != .None {
		fmt.eprintfln("pack: rpm failed: %v", err)
		return false
	}
	if err := build_pacman(p, out_dir); err != .None {
		fmt.eprintfln("pack: pacman failed: %v", err)
		return false
	}
	if err := write_local_install_script(out_dir); err != .None {
		fmt.eprintfln("pack: install.sh failed: %v", err)
		return false
	}
	return true
}

@(private, require_results)
record_artifact :: proc(p: Payload, out_dir, key, fname: string, data: []u8) -> core.Error {
	path := fmt.tprintf("%s/%s", out_dir, fname)
	core.write_file_atomic(path, data, false) or_return
	sha := core.sha256_hex(data, context.temp_allocator) or_return
	full_ver := fmt.tprintf("%s-1", p.ver)
	core.manifest_upsert(out_dir, MANIFEST_FILE, p.ver, p.glibc, p.arch, key, core.Artifact_Meta{
		file = fname,
		version = full_ver,
		sha256 = sha,
		size = u64(len(data)),
	}) or_return
	fmt.printfln("packed [%-6s] %s (%d bytes)", key, path, len(data))
	return .None
}

@(private)
sanitize_pkg_ver :: proc(ver, repl: string) -> string {
	out, _ := strings.replace_all(ver, "-", repl, context.temp_allocator)
	return out
}

@(private, require_results)
build_deb :: proc(p: Payload, out_dir: string) -> core.Error {
	d_arch := "arm64" if p.arch == "aarch64" else "amd64"
	deb_ver := fmt.tprintf("%s-1", sanitize_pkg_ver(p.ver, "~"))
	ctrl_txt := deb_control_text(p, deb_ver, d_arch)
	md5_txt := deb_md5sums(p.tree)
	postinst := fmt.tprintf("#!/bin/sh\nset -e\nif [ \"$1\" = \"configure\" ]; then\n\t%sfi\n", POST_INSTALL_CMD)

	ctrl_entries := []core.Tar_Entry{
		{path = "./", kind = .Dir, mode = 0o755, mtime = p.mtime},
		{path = "./control", kind = .File, mode = 0o644, mtime = p.mtime, data = transmute([]u8)ctrl_txt},
		{path = "./md5sums", kind = .File, mode = 0o644, mtime = p.mtime, data = transmute([]u8)md5_txt},
		{path = "./postinst", kind = .File, mode = 0o755, mtime = p.mtime, data = transmute([]u8)postinst},
	}
	ctrl_tar := core.tar_write(ctrl_entries, context.temp_allocator) or_return
	data_tar := build_tar_from_tree(p.tree, p.mtime, "./") or_return
	ctrl_gz := core.gzip_compress(ctrl_tar, context.temp_allocator) or_return
	data_gz := core.gzip_compress(data_tar, context.temp_allocator) or_return

	pkg := core.ar_write([]core.Ar_Member{
		{name = "debian-binary", data = transmute([]u8)string("2.0\n")},
		{name = "control.tar.gz", data = ctrl_gz},
		{name = "data.tar.gz", data = data_gz},
	}, p.mtime, context.temp_allocator) or_return

	fname := fmt.tprintf("%s_%s_%s.deb", PKG_ID, deb_ver, d_arch)
	return record_artifact(p, out_dir, "deb", fname, pkg)
}

@(private, require_results)
deb_control_text :: proc(p: Payload, version, d_arch: string) -> string {
	kb := u64(0)
	for e in p.tree {
		if !e.is_dir && len(e.data) > 0 {
			kb += ((u64(len(e.data)) + 4095) / 4096) * 4
		}
	}
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "Package: %s\nVersion: %s\nArchitecture: %s\n", PKG_ID, version, d_arch)
	fmt.sbprintf(&b, "Maintainer: %s\nInstalled-Size: %d\n", PKG_MAINTAINER, kb)
	if len(p.glibc) > 0 {
		fmt.sbprintf(&b, "Depends: libc6 (>= %s)\n", p.glibc)
	}
	fmt.sbprintf(&b, "Recommends: ibus\nSection: utils\nPriority: optional\nHomepage: %s\n", PKG_HOMEPAGE)
	fmt.sbprintf(&b, "Description: %s\n", PKG_SUMMARY)
	for line in strings.split_lines(PKG_DESCRIPTION, context.temp_allocator) {
		fmt.sbprintf(&b, " %s\n", line)
	}
	return strings.to_string(b)
}

@(private, require_results)
deb_md5sums :: proc(tree: []core.Tree_Entry) -> string {
	b := strings.builder_make(context.temp_allocator)
	for e in tree {
		if e.is_dir || len(e.symlink) > 0 {
			continue
		}
		hex, err := core.md5_hex(e.data, context.temp_allocator)
		if err != .None {
			continue
		}
		fmt.sbprintf(&b, "%s  %s\n", hex, e.path)
	}
	return strings.to_string(b)
}

@(private, require_results)
build_tar_from_tree :: proc(tree: []core.Tree_Entry, mtime: u64, prefix: string) -> ([]u8, core.Error) {
	extra := 1 if len(prefix) > 0 else 0
	entries, aerr := make([]core.Tar_Entry, len(tree) + extra, context.temp_allocator)
	if aerr != nil {
		return nil, .Alloc_Failed
	}
	if extra == 1 {
		entries[0] = core.Tar_Entry{path = prefix, kind = .Dir, mode = 0o755, mtime = mtime}
	}
	for e, i in tree {
		kind := core.Tar_Kind.Dir if e.is_dir else core.Tar_Kind.File
		tar_path := fmt.tprintf("%s%s", prefix, e.path) if extra == 1 else e.path
		entries[i + extra] = core.Tar_Entry{
			path = tar_path,
			kind = kind,
			mode = e.mode,
			mtime = mtime,
			data = e.data,
		}
	}
	return core.tar_write(entries, context.temp_allocator)
}

@(private, require_results)
build_pacman :: proc(p: Payload, out_dir: string) -> core.Error {
	if !core.zstd_available() {
		fmt.eprintln("pack: zstd CLI not found; required for .pkg.tar.zst")
		return .Tool_Missing
	}
	pkg_ver := fmt.tprintf("%s-1", sanitize_pkg_ver(p.ver, "."))
	installed := u64(0)
	for e in p.tree {
		if !e.is_dir {
			installed += u64(len(e.data))
		}
	}
	pkginfo := pacman_pkginfo(p, pkg_ver, installed)
	mtree_txt := pacman_mtree(p, pkginfo, ARCH_INSTALL_SCRIPT)
	mtree_zst := core.zstd_compress(transmute([]u8)mtree_txt, context.temp_allocator) or_return

	entries, aerr := make([]core.Tar_Entry, len(p.tree) + 3, context.temp_allocator)
	if aerr != nil {
		return .Alloc_Failed
	}
	entries[0] = core.Tar_Entry{path = ".PKGINFO", kind = .File, mode = 0o644, mtime = p.mtime, data = transmute([]u8)pkginfo}
	entries[1] = core.Tar_Entry{path = ".INSTALL", kind = .File, mode = 0o644, mtime = p.mtime, data = transmute([]u8)string(ARCH_INSTALL_SCRIPT)}
	entries[2] = core.Tar_Entry{path = ".MTREE", kind = .File, mode = 0o644, mtime = p.mtime, data = mtree_zst}
	for e, i in p.tree {
		kind := core.Tar_Kind.Dir if e.is_dir else core.Tar_Kind.File
		entries[i + 3] = core.Tar_Entry{path = e.path, kind = kind, mode = e.mode, mtime = p.mtime, data = e.data}
	}
	tar_bytes := core.tar_write(entries, context.temp_allocator) or_return
	zst_bytes := core.zstd_compress(tar_bytes, context.temp_allocator) or_return
	fname := fmt.tprintf("%s-%s-%s.pkg.tar.zst", PKG_ID, pkg_ver, p.arch)
	return record_artifact(p, out_dir, "pacman", fname, zst_bytes)
}

@(private, require_results)
pacman_pkginfo :: proc(p: Payload, version: string, size: u64) -> string {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "# Generated by lekha tools/pack\npkgname = %s\npkgbase = %s\nxdata = pkgtype=pkg\npkgver = %s\n", PKG_ID, PKG_ID, version)
	fmt.sbprintf(&b, "pkgdesc = %s\nurl = %s\nbuilddate = %d\npackager = %s\nsize = %d\narch = %s\nlicense = %s\n", PKG_SUMMARY, PKG_HOMEPAGE, p.mtime, PKG_MAINTAINER, size, p.arch, PKG_LICENSE)
	strings.write_string(&b, "optdepend = ibus: IBus desktop integration\n")
	return strings.to_string(b)
}

@(private, require_results)
pacman_mtree :: proc(p: Payload, pkginfo, install_script: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "#mtree\n/set type=file uid=0 gid=0\n")
	if hex, err := core.sha256_hex(transmute([]u8)pkginfo, context.temp_allocator); err == .None {
		fmt.sbprintf(&b, "./.PKGINFO time=%d.0 mode=644 size=%d sha256digest=%s\n", p.mtime, len(pkginfo), hex)
	}
	if hex, err := core.sha256_hex(transmute([]u8)install_script, context.temp_allocator); err == .None {
		fmt.sbprintf(&b, "./.INSTALL time=%d.0 mode=644 size=%d sha256digest=%s\n", p.mtime, len(install_script), hex)
	}
	for item in p.tree {
		if item.is_dir {
			fmt.sbprintf(&b, "./%s time=%d.0 mode=755 type=dir\n", item.path, p.mtime)
		} else {
			hex, _ := core.sha256_hex(item.data, context.temp_allocator)
			fmt.sbprintf(&b, "./%s time=%d.0 mode=%o size=%d sha256digest=%s\n", item.path, p.mtime, item.mode, len(item.data), hex)
		}
	}
	return strings.to_string(b)
}

@(private, require_results)
build_rpm :: proc(p: Payload, out_dir: string) -> core.Error {
	cpio_entries, aerr := make([]core.Cpio_Entry, len(p.tree), context.temp_allocator)
	if aerr != nil {
		return .Alloc_Failed
	}
	for e, i in p.tree {
		cpio_entries[i] = core.Cpio_Entry{
			path = fmt.tprintf("./%s", e.path),
			mode = e.mode,
			mtime = p.mtime,
			data = e.data,
			is_dir = e.is_dir,
		}
	}
	cpio_bytes := core.cpio_newc_write(cpio_entries, context.temp_allocator) or_return
	payload_gz := core.gzip_compress(cpio_bytes, context.temp_allocator) or_return
	main_hdr := rpm_main_header(p) or_return
	sig_hdr := rpm_sig_header(main_hdr, payload_gz, u32(len(cpio_bytes))) or_return

	nevra := fmt.tprintf("%s-%s-1.%s", PKG_ID, sanitize_pkg_ver(p.ver, "~"), p.arch)
	lead := rpm_lead(nevra, p.arch)
	pkg, perr := make([]u8, len(lead) + len(sig_hdr) + len(main_hdr) + len(payload_gz), context.temp_allocator)
	if perr != nil {
		return .Alloc_Failed
	}
	off := 0
	copy(pkg[off:], lead[:]); off += len(lead)
	copy(pkg[off:], sig_hdr); off += len(sig_hdr)
	copy(pkg[off:], main_hdr); off += len(main_hdr)
	copy(pkg[off:], payload_gz)
	return record_artifact(p, out_dir, "rpm", fmt.tprintf("%s.rpm", nevra), pkg)
}

@(private)
rpm_lead :: proc(name, arch: string) -> [96]u8 {
	lead: [96]u8
	lead[0] = 0xed
	lead[1] = 0xab
	lead[2] = 0xee
	lead[3] = 0xdb
	lead[4] = 3
	lead[5] = 0
	arch_num := u16(19) if arch == "aarch64" else u16(1)
	_ = endian.put_u16(lead[6:8], .Big, 0)
	_ = endian.put_u16(lead[8:10], .Big, arch_num)
	copy(lead[10:75], name)
	_ = endian.put_u16(lead[76:78], .Big, 1)
	_ = endian.put_u16(lead[78:80], .Big, 5)
	return lead
}

@(private, require_results)
rpm_sig_header :: proc(main_hdr, payload_gz: []u8, cpio_size: u32) -> (out: []u8, err: core.Error) {
	h: Rpm_Header
	h.entries = make([dynamic]Rpm_Tag_Entry, 0, 8, context.temp_allocator)
	main_sha := core.sha256_hex(main_hdr, context.temp_allocator) or_return
	rpm_add_str(&h, 269, .STRING, main_sha)
	rpm_add_u32(&h, 1000, []u32{u32(len(main_hdr) + len(payload_gz))})
	combined := make([]u8, len(main_hdr) + len(payload_gz), context.temp_allocator)
	copy(combined, main_hdr)
	copy(combined[len(main_hdr):], payload_gz)
	md5_sum := core.md5_bytes(combined)
	raw := make([]u8, len(md5_sum), context.temp_allocator)
	copy(raw, md5_sum[:])
	append(&h.entries, Rpm_Tag_Entry{tag = 1004, kind = .BIN, count = u32(len(raw)), raw = raw, align = 1})
	rpm_add_u32(&h, 1007, []u32{cpio_size})
	return rpm_encode_header(&h, 62, true)
}

@(private, require_results)
rpm_main_header :: proc(p: Payload) -> (out: []u8, err: core.Error) {
	h: Rpm_Header
	h.entries = make([dynamic]Rpm_Tag_Entry, 0, 48, context.temp_allocator)
	total_size := rpm_add_files(&h, p.tree, p.mtime) or_return
	rpm_ver := sanitize_pkg_ver(p.ver, "~")
	rpm_add_str(&h, 1000, .STRING, PKG_ID)
	rpm_add_str(&h, 1001, .STRING, rpm_ver)
	rpm_add_str(&h, 1002, .STRING, "1")
	rpm_add_str(&h, 1004, .I18NSTRING, PKG_SUMMARY)
	rpm_add_str(&h, 1005, .I18NSTRING, PKG_DESCRIPTION)
	rpm_add_u32(&h, 1006, []u32{u32(p.mtime & 0xFFFF_FFFF)})
	rpm_add_u32(&h, 1009, []u32{total_size})
	rpm_add_str(&h, 1014, .STRING, PKG_LICENSE)
	rpm_add_str(&h, 1016, .I18NSTRING, "Applications/Text")
	rpm_add_str(&h, 1020, .STRING, PKG_HOMEPAGE)
	rpm_add_str(&h, 1021, .STRING, "linux")
	rpm_add_str(&h, 1022, .STRING, p.arch)
	rpm_add_str(&h, 1024, .STRING, POST_INSTALL_CMD)
	rpm_add_str(&h, 1085, .STRING, "/bin/sh")
	rpm_add_strs(&h, 1047, []string{PKG_ID})
	rpm_add_u32(&h, 1112, []u32{8})
	rpm_add_strs(&h, 1113, []string{fmt.tprintf("%s-1", rpm_ver)})
	if len(p.glibc) > 0 {
		rpm_add_u32(&h, 1048, []u32{8 | 4})
		rpm_add_strs(&h, 1049, []string{"glibc"})
		rpm_add_strs(&h, 1050, []string{p.glibc})
	}
	rpm_add_strs(&h, 5046, []string{"ibus"})
	rpm_add_strs(&h, 5047, []string{""})
	rpm_add_u32(&h, 5048, []u32{0})
	rpm_add_str(&h, 1124, .STRING, "cpio")
	rpm_add_str(&h, 1125, .STRING, "gzip")
	rpm_add_str(&h, 1126, .STRING, "9")
	rpm_add_u32(&h, 5011, []u32{8})
	rpm_add_str(&h, 5062, .STRING, "utf-8")
	return rpm_encode_header(&h, 63, false)
}

@(private, require_results)
rpm_add_files :: proc(h: ^Rpm_Header, tree: []core.Tree_Entry, mtime: u64) -> (total: u32, err: core.Error) {
	n := len(tree)
	sizes := make([]u32, n, context.temp_allocator)
	modes := make([]u16, n, context.temp_allocator)
	rdevs := make([]u16, n, context.temp_allocator)
	mtimes := make([]u32, n, context.temp_allocator)
	flags := make([]u32, n, context.temp_allocator)
	digests := make([]string, n, context.temp_allocator)
	links := make([]string, n, context.temp_allocator)
	users := make([]string, n, context.temp_allocator)
	groups := make([]string, n, context.temp_allocator)
	dir_idxs := make([]u32, n, context.temp_allocator)
	bases := make([]string, n, context.temp_allocator)
	dirs := make([dynamic]string, 0, 12, context.temp_allocator)
	dir_map := make(map[string]u32, 12, context.temp_allocator)

	for e, i in tree {
		mtimes[i] = u32(mtime & 0xFFFF_FFFF)
		users[i] = "root"
		groups[i] = "root"
		if e.is_dir {
			modes[i] = u16(core.CPIO_IFDIR | (e.mode & 0o7777))
		} else {
			modes[i] = u16(core.CPIO_IFREG | (e.mode & 0o7777))
			sizes[i] = u32(len(e.data))
			total += u32(len(e.data))
			digests[i] = core.sha256_hex(e.data, context.temp_allocator) or_return
		}
		slash := strings.last_index_byte(e.path, '/')
		dir_str := "/" if slash < 0 else fmt.tprintf("/%s/", e.path[:slash])
		bases[i] = e.path if slash < 0 else e.path[slash + 1:]
		didx, seen := dir_map[dir_str]
		if !seen {
			didx = u32(len(dirs))
			dir_map[dir_str] = didx
			append(&dirs, dir_str)
		}
		dir_idxs[i] = didx
	}
	rpm_add_u32(h, 1028, sizes)
	rpm_add_u16(h, 1030, modes)
	rpm_add_u16(h, 1033, rdevs)
	rpm_add_u32(h, 1034, mtimes)
	rpm_add_strs(h, 1035, digests)
	rpm_add_strs(h, 1036, links)
	rpm_add_u32(h, 1037, flags)
	rpm_add_strs(h, 1039, users)
	rpm_add_strs(h, 1040, groups)
	rpm_add_u32(h, 1116, dir_idxs)
	rpm_add_strs(h, 1117, bases)
	rpm_add_strs(h, 1118, dirs[:])
	return total, .None
}

@(private)
rpm_add_str :: proc(h: ^Rpm_Header, tag: u32, kind: Rpm_Type, val: string) {
	raw := make([]u8, len(val) + 1, context.temp_allocator)
	copy(raw, val)
	append(&h.entries, Rpm_Tag_Entry{tag = tag, kind = kind, count = 1, raw = raw, align = 1})
}

@(private)
rpm_add_strs :: proc(h: ^Rpm_Header, tag: u32, vals: []string) {
	total := 0
	for s in vals {
		total += len(s) + 1
	}
	raw := make([]u8, total, context.temp_allocator)
	off := 0
	for s in vals {
		copy(raw[off:], s)
		off += len(s) + 1
	}
	append(&h.entries, Rpm_Tag_Entry{tag = tag, kind = .STRING_ARRAY, count = u32(len(vals)), raw = raw, align = 1})
}

@(private)
rpm_add_u32 :: proc(h: ^Rpm_Header, tag: u32, vals: []u32) {
	raw := make([]u8, len(vals) * 4, context.temp_allocator)
	for v, i in vals {
		_ = endian.put_u32(raw[i * 4:(i + 1) * 4], .Big, v)
	}
	append(&h.entries, Rpm_Tag_Entry{tag = tag, kind = .INT32, count = u32(len(vals)), raw = raw, align = 4})
}

@(private)
rpm_add_u16 :: proc(h: ^Rpm_Header, tag: u32, vals: []u16) {
	raw := make([]u8, len(vals) * 2, context.temp_allocator)
	for v, i in vals {
		_ = endian.put_u16(raw[i * 2:(i + 1) * 2], .Big, v)
	}
	append(&h.entries, Rpm_Tag_Entry{tag = tag, kind = .INT16, count = u32(len(vals)), raw = raw, align = 2})
}

@(private, require_results)
rpm_encode_header :: proc(h: ^Rpm_Header, region_tag: u32, pad_to_8: bool) -> ([]u8, core.Error) {
	nindex := u32(len(h.entries) + 1)
	region_val := make([]u8, 16, context.temp_allocator)
	_ = endian.put_u32(region_val[0:4], .Big, region_tag)
	_ = endian.put_u32(region_val[4:8], .Big, u32(Rpm_Type.BIN))
	_ = endian.put_u32(region_val[8:12], .Big, u32(-i32(nindex * 16)))
	_ = endian.put_u32(region_val[12:16], .Big, 16)

	sort.quick_sort_proc(h.entries[:], proc(a, b: Rpm_Tag_Entry) -> int {
		if a.tag < b.tag { return -1 }
		if a.tag > b.tag { return 1 }
		return 0
	})

	store := make([dynamic]u8, 0, 2048, context.temp_allocator)
	idx_bytes := make([]u8, int(nindex) * 16, context.temp_allocator)
	for e, i in h.entries {
		for e.align > 1 && len(store) % e.align != 0 {
			append(&store, u8(0))
		}
		off := u32(len(store))
		append(&store, ..e.raw)
		row := idx_bytes[(i + 1) * 16:(i + 2) * 16]
		_ = endian.put_u32(row[0:4], .Big, e.tag)
		_ = endian.put_u32(row[4:8], .Big, u32(e.kind))
		_ = endian.put_u32(row[8:12], .Big, off)
		_ = endian.put_u32(row[12:16], .Big, e.count)
	}
	region_off := u32(len(store))
	append(&store, ..region_val)
	_ = endian.put_u32(idx_bytes[0:4], .Big, region_tag)
	_ = endian.put_u32(idx_bytes[4:8], .Big, u32(Rpm_Type.BIN))
	_ = endian.put_u32(idx_bytes[8:12], .Big, region_off)
	_ = endian.put_u32(idx_bytes[12:16], .Big, 16)

	padded_len := 16 + len(idx_bytes) + len(store)
	if pad_to_8 && (padded_len % 8) != 0 {
		padded_len += 8 - (padded_len % 8)
	}
	out, aerr := make([]u8, padded_len, context.temp_allocator)
	if aerr != nil {
		return nil, .Alloc_Failed
	}
	out[0] = 0x8e
	out[1] = 0xad
	out[2] = 0xe8
	out[3] = 0x01
	_ = endian.put_u32(out[8:12], .Big, nindex)
	_ = endian.put_u32(out[12:16], .Big, u32(len(store)))
	copy(out[16:], idx_bytes)
	copy(out[16 + len(idx_bytes):], store[:])
	return out, .None
}

@(private, require_results)
write_local_install_script :: proc(out_dir: string) -> core.Error {
	path := fmt.tprintf("%s/install.sh", out_dir)
	core.write_file_atomic(path, transmute([]u8)string(LOCAL_INSTALL_SCRIPT), true) or_return
	fmt.printfln("packed [%-6s] %s (%d bytes)", "script", path, len(LOCAL_INSTALL_SCRIPT))
	return .None
}

@(private)
LOCAL_INSTALL_SCRIPT :: `#!/bin/sh
# Install Lekha for the current user (~/.local/bin/lekha) or system-wide (--system).
set -eu

SYSTEM=0

usage() {
	cat <<EOF
usage: install.sh [--system] [--help]

  (default)  Install lekha to ~/.local/bin/lekha and run lekha setup
  --system   Install lekha to /usr/bin/lekha with sudo and run lekha setup --system
  -h, --help Show this help
EOF
}

for arg in "$@"; do
	case "$arg" in
		--system) SYSTEM=1 ;;
		-h|--help) usage; exit 0 ;;
		*) printf 'install.sh: unknown option: %s\n' "$arg" >&2; exit 2 ;;
	esac
done

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
if [ -x "$script_dir/lekha" ]; then
	src_bin="$script_dir/lekha"
elif [ -x "$script_dir/../lekha" ]; then
	src_bin="$script_dir/../lekha"
elif [ -x "./build/lekha" ]; then
	src_bin="./build/lekha"
elif [ -x "./lekha" ]; then
	src_bin="./lekha"
else
	printf 'install.sh: lekha binary not found next to install.sh or at build/lekha\n' >&2
	exit 1
fi

if [ "$SYSTEM" -eq 1 ]; then
	if [ "$(id -u)" -eq 0 ]; then
		install -m 0755 "$src_bin" /usr/bin/lekha
	else
		sudo install -m 0755 "$src_bin" /usr/bin/lekha
	fi
	/usr/bin/lekha setup --system
else
	bin_dir="${HOME}/.local/bin"
	mkdir -p "$bin_dir"
	install -m 0755 "$src_bin" "$bin_dir/lekha"
	"$bin_dir/lekha" setup
fi
`
