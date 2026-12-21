package main

import "core:fmt"
import "core:os"
import "core:strings"

@(private)
DEFAULT_OUT :: "build/dict.bin"

@(private, require_results)
parse_out_path :: proc() -> (path: string, ok: bool) {
	path = DEFAULT_OUT
	for arg in os.args[1:] {
		if strings.has_prefix(arg, "-out:") {
			value := arg[len("-out:"):]
			if len(value) == 0 {
				fmt.eprintf("dictc: empty -out path\n")
				return "", false
			}
			path = value
			continue
		}
		fmt.eprintf("dictc: unknown argument: %s\n", arg)
		return "", false
	}
	return path, true
}

main :: proc() {
	out_path, args_ok := parse_out_path()
	if !args_ok {
		os.exit(2)
	}
	sections, sections_ok := load_sections(context.allocator)
	if !sections_ok {
		os.exit(1)
	}
	defer {
		for s in sections {
			delete(s.data, context.allocator)
		}
		delete(sections, context.allocator)
	}
	blob, blob_ok := blob_build(sections, context.allocator)
	if !blob_ok {
		os.exit(1)
	}
	defer delete(blob, context.allocator)
	if !write_blob_file(out_path, blob) {
		os.exit(1)
	}
	for s in sections {
		fmt.printf("%s: %d entries, %d bytes\n", section_kind_name(s.kind), s.entry_count, len(s.data))
	}
	fmt.printf("blob: %d bytes -> %s\n", len(blob), out_path)
}
