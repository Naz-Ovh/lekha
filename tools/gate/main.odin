package main

// Gate runner for Lekha (just check / just test / just check-cross).
// Discovers every package directory under cmd/, src/ and tools/ (any
// directory holding .odin files; "test" runs only where a *_test.odin
// file exists) and runs odin check/test per package, programs without
// -no-entry-point, libraries with it. Written in Odin (core:os only)
// so the justfile recipes need no shell syntax beyond invoking this
// tool. Both collections (onaz and lekha) are passed to every odin
// call.

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:sort"
import "core:strings"

VET :: "-vet -vet-style -vet-semicolon -vet-tabs -vet-using-param -vet-nil-deref -vet-uninitialized -vet-atomic-access -disallow-do -warnings-as-errors"
COLLECTION_DIRS :: [?]string{"cmd", "src", "tools"}
SKIPPED_DIRS :: [?]string{"vendor", "ref", "build", "data", "docs", ".git"}
CROSS_TARGET :: "linux_arm64"

Pkg :: struct {
	dir:        string,
	is_main:    bool,
	has_test:   bool,
	test_files: [dynamic]string,
}

main :: proc() {
	mode := "check"
	root := "."
	if len(os.args) > 1 {
		mode = os.args[1]
	}
	if len(os.args) > 2 {
		root = os.args[2]
	}
	pkgs, ok := discover(root, context.allocator)
	if !ok {
		fmt.eprintf("gate: discovery failed under %s\n", root)
		os.exit(1)
	}
	defer {
		for pkg in pkgs {
			for test_file in pkg.test_files {
				delete(test_file, context.allocator)
			}
			delete(pkg.test_files)
			delete(pkg.dir, context.allocator)
		}
		delete(pkgs, context.allocator)
	}
	switch mode {
	case "list":
		for p in pkgs {
			fmt.printf("%s main=%v test=%v\n", p.dir, p.is_main, p.has_test)
		}
		fmt.printf("gate: %d packages\n", len(pkgs))
	case "check", "test":
		code := run_gate(root, pkgs, mode == "test", {}, context.allocator)
		os.exit(code)
	case "check-cross":
		code := run_gate(root, pkgs, false, {CROSS_TARGET}, context.allocator)
		os.exit(code)
	case:
		fmt.eprintf("gate: unknown mode %s (check|test|check-cross|list)\n", mode)
		os.exit(2)
	}
}

// discover walks root and returns every directory containing at least
// one .odin file, sorted by directory. Only cmd/, src/ and tools/ are
// walked; vendor/, ref/, build/, data/ and docs/ are always skipped.
// A directory is a program when a non-test file declares "package main".
discover :: proc(root: string, allocator := context.allocator) -> ([]Pkg, bool) {
	pkgs: [dynamic]Pkg
	pkgs.allocator = allocator
	abs_root := absolute_root(root)
	w := os.walker_create(abs_root)
	defer os.walker_destroy(&w)
	for info in os.walker_walk(&w) {
		if path, err := os.walker_error(&w); err != nil {
			fmt.eprintf("gate: walk %s: %s\n", path, err)
			delete(pkgs)
			return nil, false
		}
		if info.type == .Directory {
			if is_skipped_dir(abs_root, info.fullpath) {
				os.walker_skip_dir(&w)
			}
			continue
		}
		if !strings.has_suffix(info.name, ".odin") {
			continue
		}
		dir := dir_of(abs_root, info.fullpath)
		idx := pkg_index(pkgs[:], dir)
		if idx < 0 {
			owned, cerr := strings.clone(dir, allocator)
			if cerr != nil {
				delete(pkgs)
				return nil, false
			}
			append(&pkgs, Pkg{dir = owned})
			idx = len(pkgs) - 1
		}
		if strings.has_suffix(info.name, "_test.odin") {
			pkgs[idx].has_test = true
			test_path, clone_err := strings.clone(info.fullpath, allocator)
			if clone_err != nil {
				delete(pkgs)
				return nil, false
			}
			append(&pkgs[idx].test_files, test_path)
		} else if package_is_main(info.fullpath) {
			pkgs[idx].is_main = true
		}
	}
	sort.quick_sort_proc(pkgs[:], proc(a, b: Pkg) -> int { return strings.compare(a.dir, b.dir) })
	return pkgs[:], true
}

is_skipped_dir :: proc(abs_root: string, fullpath: string) -> bool {
	name := fullpath
	parent := ""
	for i := len(fullpath) - 1; i >= 0; i -= 1 {
		if fullpath[i] == '/' || fullpath[i] == '\\' {
			name = fullpath[i + 1:]
			parent = fullpath[:i]
			break
		}
	}
	for skipped in SKIPPED_DIRS {
		if name == skipped {
			return true
		}
	}
	if parent == abs_root {
		for allowed in COLLECTION_DIRS {
			if name == allowed {
				return false
			}
		}
		return true
	}
	return false
}

// absolute_root resolves root against the current directory for
// stripping walked (absolute) paths back to package directories.
absolute_root :: proc(root: string) -> string {
	if strings.has_prefix(root, "/") || strings.contains(root, "\\") {
		return root
	}
	cwd, err := os.get_working_directory(context.temp_allocator)
	if err != nil || len(cwd) == 0 {
		return root
	}
	if root == "." || root == "./" {
		return cwd
	}
	trimmed := strings.trim_left(root, "./")
	return fmt.tprintf("%s/%s", cwd, trimmed)
}

// dir_of normalizes a walked file path to its package directory
// relative to root ("src/config"); files at the root give ".".
dir_of :: proc(root: string, fullpath: string) -> string {
	rel := fullpath
	if strings.has_prefix(rel, root) {
		rel = rel[len(root):]
	}
	rel = strings.trim_left(rel, "/\\")
	end := len(rel)
	for i := len(rel) - 1; i >= 0; i -= 1 {
		if rel[i] == '/' || rel[i] == '\\' {
			end = i
			break
		}
	}
	if end == 0 || end == len(rel) {
		if end == 0 && len(rel) > 0 {
			return "."
		}
		return "."
	}
	return rel[:end]
}

pkg_index :: proc(pkgs: []Pkg, dir: string) -> int {
	for p, i in pkgs {
		if p.dir == dir {
			return i
		}
	}
	return -1
}

// package_is_main scans a source file for its package clause.
package_is_main :: proc(path: string) -> bool {
	data, rerr := os.read_entire_file(path, context.temp_allocator)
	if rerr != nil {
		return false
	}
	text := string(data)
	for len(text) > 0 {
		nl := strings.index_byte(text, '\n')
		line := text
		if nl >= 0 {
			line = text[:nl]
			text = text[nl + 1:]
		} else {
			text = ""
		}
		line = strings.trim_space(line)
		if strings.has_prefix(line, "package ") {
			return strings.trim_space(line[len("package "):]) == "main"
		}
	}
	return false
}

// collection_path resolves a collection root relative to the gate root.
collection_path :: proc(root: string, rel: string) -> string {
	if root == "." || root == "./" {
		return rel
	}
	trimmed := strings.trim_right(root, "/\\")
	p, err := filepath.join({trimmed, rel}, context.temp_allocator)
	if err != nil {
		return rel
	}
	return p
}

// run_gate runs the check (or test) command for each selected
// package, once per target (native only when targets is empty).
// It prints one progress line per command, keeps going after a
// failure, and returns 1 when any command failed.
run_gate :: proc(root: string, pkgs: []Pkg, testing_mode: bool, targets: []string, allocator := context.allocator) -> int {
	failures := 0
	run_count := 0
	targets := targets
	if len(targets) == 0 {
		targets = {""}
	}
	if testing_mode {
		_ = os.make_directory_all(collection_path(root, "build/tmp"))
	}
	for pkg in pkgs {
		if testing_mode && !pkg.has_test {
			continue
		}
		for target in targets {
			run_count += 1
			label := pkg.dir
			if len(target) > 0 {
				label = fmt.tprintf("%s [%s]", pkg.dir, target)
			}
			fmt.printf("gate: %s %s\n", testing_mode ? "test" : "check", label)
			args := gate_args(root, pkg, testing_mode, target, allocator)
			code := run_command(args)
			free_all(context.temp_allocator)
			if code != 0 {
				failures += 1
				fmt.eprintf("gate: FAIL %s (exit %d)\n", label, code)
			}
		}
	}
	if failures > 0 {
		fmt.printf("gate: %d of %d commands failed\n", failures, run_count)
		return 1
	}
	fmt.printf("gate: all %d commands passed (%d packages)\n", run_count, len(pkgs))
	return 0
}

gate_args :: proc(root: string, pkg: Pkg, testing_mode: bool, target: string, allocator := context.allocator) -> []string {
	args: [dynamic]string
	args.allocator = allocator
	defer delete(args)
	verb := testing_mode ? "test" : "check"
	append(&args, "odin", verb, pkg.dir)
	append(&args, fmt.tprintf("-collection:onaz=%s", collection_path(root, "vendor/onaz/lib")))
	append(&args, fmt.tprintf("-collection:lekha=%s", collection_path(root, "src")))
	if !testing_mode && !pkg.is_main {
		append(&args, "-no-entry-point")
	}
	if len(target) > 0 {
		append(&args, fmt.tprintf("-target:%s", target))
	}
	for flag in strings.fields(VET) {
		append(&args, flag)
	}
	if testing_mode {
		slug, _ := strings.replace_all(pkg.dir, "/", "-", context.temp_allocator)
		slug, _ = strings.replace_all(slug, "\\", "-", context.temp_allocator)
		append(&args, fmt.tprintf("-out:%s/test-%s", collection_path(root, "build/tmp"), slug))
		append(&args, "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true", "-thread-count:6")
	}
	result := make([]string, len(args), allocator)
	copy(result, args[:])
	return result
}

run_command :: proc(args: []string) -> int {
	proc_desc := os.Process_Desc{
		command = args,
		stdout  = os.stdout,
		stderr  = os.stderr,
	}
	process, serr := os.process_start(proc_desc)
	if serr != nil {
		fmt.eprintf("gate: cannot start %s: %s\n", strings.join(args, " "), serr)
		return 1
	}
	state, werr := os.process_wait(process)
	if werr != nil {
		fmt.eprintf("gate: wait failed: %s\n", werr)
		return 1
	}
	delete(args, context.allocator)
	if !state.success {
		if state.exit_code != 0 {
			return state.exit_code
		}
		return 1
	}
	return 0
}
