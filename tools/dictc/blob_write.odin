package main

import "core:fmt"
import "core:os"
import "core:strings"

@(private="package")
Section_Kind :: enum u32 {
	Words           = 1,
	Patterns        = 2,
	Common_Suffixes = 3,
	Suffix          = 4,
	Autocorrect     = 5,
	Probhat         = 6,
}

@(private="package")
Blob_Section :: struct {
	kind:        Section_Kind,
	entry_count: int,
	data:        []byte,
}

@(private)
BLOB_MAGIC :: "LEKHADB1"
@(private)
BLOB_VERSION :: u32(1)
@(private)
BLOB_HEADER_SIZE :: 16
@(private)
BLOB_SECTION_SIZE :: 12
@(private)
SECTION_KIND_COUNT :: 6

@(private)
blob_put_u32 :: proc(b: []byte, off: int, v: u32) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
	b[off + 2] = byte(v >> 16)
	b[off + 3] = byte(v >> 24)
}

@(private="package")
section_kind_name :: proc(kind: Section_Kind) -> string {
	switch kind {
	case .Words:
		return "words"
	case .Patterns:
		return "patterns"
	case .Common_Suffixes:
		return "common_suffixes"
	case .Suffix:
		return "suffix"
	case .Autocorrect:
		return "autocorrect"
	case .Probhat:
		return "probhat"
	}
	return "unknown"
}

// Builds the blob container from all six sections; every kind must appear once.
@(private="package", require_results)
blob_build :: proc(sections: []Blob_Section, allocator := context.allocator) -> (out: []byte, ok: bool) {
	if len(sections) != SECTION_KIND_COUNT {
		fmt.eprintf("dictc: expected %d sections, got %d\n", SECTION_KIND_COUNT, len(sections))
		return nil, false
	}
	seen: [SECTION_KIND_COUNT]bool
	total := u64(BLOB_HEADER_SIZE) + u64(len(sections)) * u64(BLOB_SECTION_SIZE)
	for s in sections {
		kind := u32(s.kind)
		if kind < 1 || kind > SECTION_KIND_COUNT {
			fmt.eprintf("dictc: unknown section kind %d\n", kind)
			return nil, false
		}
		if seen[int(kind - 1)] {
			fmt.eprintf("dictc: duplicate section %s\n", section_kind_name(s.kind))
			return nil, false
		}
		seen[int(kind - 1)] = true
		total += u64(len(s.data))
	}
	for present, i in seen {
		if !present {
			fmt.eprintf("dictc: missing section kind %d\n", i + 1)
			return nil, false
		}
	}
	if total > u64(max(u32)) {
		fmt.eprintf("dictc: blob is too large\n")
		return nil, false
	}

	out = make([]byte, int(total), allocator)
	magic := BLOB_MAGIC
	for i in 0 ..< 8 {
		out[i] = magic[i]
	}
	blob_put_u32(out, 8, BLOB_VERSION)
	blob_put_u32(out, 12, u32(len(sections)))
	offset := u64(BLOB_HEADER_SIZE) + u64(len(sections)) * u64(BLOB_SECTION_SIZE)
	for s, i in sections {
		eoff := BLOB_HEADER_SIZE + i * BLOB_SECTION_SIZE
		blob_put_u32(out, eoff, u32(s.kind))
		blob_put_u32(out, eoff + 4, u32(offset))
		blob_put_u32(out, eoff + 8, u32(len(s.data)))
		copy(out[int(offset):], s.data)
		offset += u64(len(s.data))
	}
	return out, true
}

// Writes data to path through a temp file, flush, and rename.
@(private="package", require_results)
write_blob_file :: proc(path: string, data: []byte) -> (ok: bool) {
	dir := os.dir(path)
	if len(dir) > 0 && dir != "." && !os.is_directory(dir) {
		if derr := os.mkdir_all(dir); derr != nil && !os.is_directory(dir) {
			fmt.eprintf("dictc: create directory %s: %s\n", dir, derr)
			return false
		}
	}
	temp_dir := dir
	if temp_dir == "" {
		temp_dir = "."
	}
	f, ferr := os.create_temp_file(temp_dir, ".dict-*.tmp")
	if ferr != nil {
		fmt.eprintf("dictc: create temp file in %s: %s\n", temp_dir, ferr)
		return false
	}
	temp_path, cerr := strings.clone(os.name(f), context.allocator)
	if cerr != nil {
		_ = os.close(f)
		fmt.eprintf("dictc: out of memory cloning temp path\n")
		return false
	}
	defer delete(temp_path, context.allocator)

	committed := false
	defer if !committed {
		if rerr := os.remove(temp_path); rerr != nil && rerr != .Not_Exist {
			fmt.eprintf("dictc: remove %s: %s\n", temp_path, rerr)
		}
	}
	closed := false
	defer if !closed {
		if cerr := os.close(f); cerr != nil {
			fmt.eprintf("dictc: close %s: %s\n", temp_path, cerr)
		}
	}

	written, werr := os.write(f, data)
	if werr != nil || written != len(data) {
		fmt.eprintf("dictc: write %s: %s\n", temp_path, werr)
		return false
	}
	if serr := os.sync(f); serr != nil {
		fmt.eprintf("dictc: sync %s: %s\n", temp_path, serr)
		return false
	}
	if cerr := os.close(f); cerr != nil {
		closed = true
		fmt.eprintf("dictc: close %s: %s\n", temp_path, cerr)
		return false
	}
	closed = true
	if rerr := os.rename(temp_path, path); rerr != nil {
		fmt.eprintf("dictc: rename %s to %s: %s\n", temp_path, path, rerr)
		return false
	}
	committed = true
	return true
}
