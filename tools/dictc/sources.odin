package main

import "core:fmt"
import "core:os"
import "core:strings"
import njson "onaz:encoding/njson"

@(private)
WORDS_PATH :: "data/upodesh/source-words.txt"
@(private)
PATTERNS_PATH :: "data/upodesh/preprocessed-patterns.json"
@(private)
COMMON_SUFFIXES_PATH :: "data/upodesh/source-common-patterns.txt"
@(private)
SUFFIX_PATH :: "data/riti/suffix.json"
@(private)
AUTOCORRECT_PATH :: "data/riti/autocorrect.json"
@(private)
PROBHAT_PATH :: "data/riti/Probhat.json"

@(private, require_results)
source_read_file :: proc(path: string, allocator := context.allocator) -> (data: []byte, ok: bool) {
	result, err := os.read_entire_file(path, allocator)
	if err != nil {
		fmt.eprintf("dictc: read %s: %s\n", path, err)
		return nil, false
	}
	return result, true
}

@(private, require_results)
source_parse_json :: proc(path: string, raw: []byte) -> (doc: njson.Document, ok: bool) {
	parsed, perr := njson.parse_bytes(raw)
	if perr.code != .None {
		fmt.eprintf("dictc: parse %s: %s (line %d, col %d)\n", path, perr.msg, perr.line, perr.col)
		return njson.Document{}, false
	}
	return parsed, true
}

@(private, require_results)
load_words :: proc(allocator := context.allocator) -> (out: []byte, count: int, ok: bool) {
	raw, rok := source_read_file(WORDS_PATH, allocator)
	if !rok {
		return nil, 0, false
	}
	defer delete(raw, allocator)

	words: [dynamic]string
	words.allocator = allocator
	defer delete(words)
	text := string(raw)
	for line in strings.split_lines_iterator(&text) {
		word := strings.trim_space(line)
		if len(word) > 0 {
			append(&words, word)
		}
	}
	data, bok := trie_build(words[:], allocator)
	if !bok {
		fmt.eprintf("dictc: build words trie failed\n")
		return nil, 0, false
	}
	return data, len(words), true
}

@(private, require_results)
load_patterns :: proc(allocator := context.allocator) -> (out: []byte, count: int, ok: bool) {
	raw, rok := source_read_file(PATTERNS_PATH, allocator)
	if !rok {
		return nil, 0, false
	}
	defer delete(raw, allocator)
	doc, pok := source_parse_json(PATTERNS_PATH, raw)
	if !pok {
		return nil, 0, false
	}
	defer njson.document_destroy(&doc)
	if njson.node_kind(&doc, doc.root) != .Object {
		fmt.eprintf("dictc: %s: root is not an object\n", PATTERNS_PATH)
		return nil, 0, false
	}

	entries: [dynamic]Str_Entry
	entries.allocator = allocator
	defer {
		for e in entries {
			delete(e.vals, allocator)
		}
		delete(entries)
	}
	it := njson.object_iter(&doc, doc.root)
	for {
		key, obj_id, more := njson.object_iter_next(&it)
		if !more {
			break
		}
		if njson.node_kind(&doc, obj_id) != .Object {
			fmt.eprintf("dictc: %s: pattern %q is not an object\n", PATTERNS_PATH, key)
			return nil, 0, false
		}
		trans_id, has_trans := njson.object_get(&doc, obj_id, "transliterate")
		if !has_trans || njson.node_kind(&doc, trans_id) != .Array {
			fmt.eprintf("dictc: %s: pattern %q has no transliterate array\n", PATTERNS_PATH, key)
			return nil, 0, false
		}
		flags: u16 = 0
		opt_id, has_opt := njson.object_get(&doc, obj_id, "entireBlockOptional")
		if has_opt {
			opt_val, opt_ok := njson.node_as_bool(&doc, opt_id)
			if !opt_ok {
				fmt.eprintf("dictc: %s: pattern %q entireBlockOptional is not a bool\n", PATTERNS_PATH, key)
				return nil, 0, false
			}
			if opt_val {
				flags = 1
			}
		}

		vals := make([]string, njson.node_len(&doc, trans_id), allocator)
		append(&entries, Str_Entry{key = key, flags = flags, vals = vals})
		arr_it := njson.array_iter(&doc, trans_id)
		vi := 0
		for {
			elem_id, elem_ok := njson.array_iter_next(&arr_it)
			if !elem_ok {
				break
			}
			s, sok := njson.node_as_string(&doc, elem_id)
			if !sok || vi >= len(vals) {
				fmt.eprintf("dictc: %s: pattern %q transliterate element is not a string\n", PATTERNS_PATH, key)
				return nil, 0, false
			}
			vals[vi] = s
			vi += 1
		}
		if vi != len(vals) {
			fmt.eprintf("dictc: %s: pattern %q transliterate length mismatch\n", PATTERNS_PATH, key)
			return nil, 0, false
		}
	}
	count = len(entries)
	data, bok := str_map_build(entries[:], allocator)
	if !bok {
		fmt.eprintf("dictc: %s: failed to build patterns section\n", PATTERNS_PATH)
		return nil, 0, false
	}
	return data, count, true
}

@(private, require_results)
load_line_map :: proc(path: string, allocator := context.allocator) -> (out: []byte, count: int, ok: bool) {
	raw, rok := source_read_file(path, allocator)
	if !rok {
		return nil, 0, false
	}
	defer delete(raw, allocator)

	entries: [dynamic]Str_Entry
	entries.allocator = allocator
	defer delete(entries)
	text := string(raw)
	for line in strings.split_lines_iterator(&text) {
		key := strings.trim_space(line)
		if len(key) > 0 {
			append(&entries, Str_Entry{key = key})
		}
	}
	data, bok := str_map_build(entries[:], allocator)
	if !bok {
		fmt.eprintf("dictc: %s: failed to build section (duplicate key or limit)\n", path)
		return nil, 0, false
	}
	return data, len(entries), true
}

@(private, require_results)
load_flat_json_map :: proc(path: string, allocator := context.allocator) -> (out: []byte, count: int, ok: bool) {
	raw, rok := source_read_file(path, allocator)
	if !rok {
		return nil, 0, false
	}
	defer delete(raw, allocator)
	doc, pok := source_parse_json(path, raw)
	if !pok {
		return nil, 0, false
	}
	defer njson.document_destroy(&doc)
	if njson.node_kind(&doc, doc.root) != .Object {
		fmt.eprintf("dictc: %s: root is not an object\n", path)
		return nil, 0, false
	}

	pair_count := njson.node_len(&doc, doc.root)
	values := make([]string, pair_count, allocator)
	defer delete(values, allocator)
	entries := make([]Str_Entry, pair_count, allocator)
	defer delete(entries, allocator)
	it := njson.object_iter(&doc, doc.root)
	i := 0
	for {
		key, val_id, more := njson.object_iter_next(&it)
		if !more {
			break
		}
		if i >= pair_count {
			fmt.eprintf("dictc: %s: object pair count mismatch\n", path)
			return nil, 0, false
		}
		val, vok := njson.node_as_string(&doc, val_id)
		if !vok {
			fmt.eprintf("dictc: %s: value for %q is not a string\n", path, key)
			return nil, 0, false
		}
		values[i] = val
		entries[i] = Str_Entry{key = key, vals = values[i:i + 1]}
		i += 1
	}
	if i != pair_count {
		fmt.eprintf("dictc: %s: object pair count mismatch\n", path)
		return nil, 0, false
	}
	data, bok := str_map_build(entries, allocator)
	if !bok {
		fmt.eprintf("dictc: %s: failed to build section (duplicate key or limit)\n", path)
		return nil, 0, false
	}
	return data, pair_count, true
}

@(private, require_results)
load_probhat :: proc(allocator := context.allocator) -> (out: []byte, count: int, ok: bool) {
	raw, rok := source_read_file(PROBHAT_PATH, allocator)
	if !rok {
		return nil, 0, false
	}
	defer delete(raw, allocator)
	doc, pok := source_parse_json(PROBHAT_PATH, raw)
	if !pok {
		return nil, 0, false
	}
	defer njson.document_destroy(&doc)
	if njson.node_kind(&doc, doc.root) != .Object {
		fmt.eprintf("dictc: %s: root is not an object\n", PROBHAT_PATH)
		return nil, 0, false
	}
	layout_id, has_layout := njson.object_get(&doc, doc.root, "layout")
	if !has_layout || njson.node_kind(&doc, layout_id) != .Object {
		fmt.eprintf("dictc: %s: missing layout object\n", PROBHAT_PATH)
		return nil, 0, false
	}

	pair_count := njson.node_len(&doc, layout_id)
	values := make([]string, pair_count, allocator)
	defer delete(values, allocator)
	entries := make([]Str_Entry, pair_count, allocator)
	defer delete(entries, allocator)
	it := njson.object_iter(&doc, layout_id)
	kept := 0
	for {
		key, val_id, more := njson.object_iter_next(&it)
		if !more {
			break
		}
		val, vok := njson.node_as_string(&doc, val_id)
		if !vok {
			fmt.eprintf("dictc: %s: value for %q is not a string\n", PROBHAT_PATH, key)
			return nil, 0, false
		}
		if len(val) == 0 {
			continue
		}
		if kept >= pair_count {
			fmt.eprintf("dictc: %s: object pair count mismatch\n", PROBHAT_PATH)
			return nil, 0, false
		}
		values[kept] = val
		entries[kept] = Str_Entry{key = key, vals = values[kept:kept + 1]}
		kept += 1
	}
	data, bok := str_map_build(entries[:kept], allocator)
	if !bok {
		fmt.eprintf("dictc: %s: failed to build section (duplicate key or limit)\n", PROBHAT_PATH)
		return nil, 0, false
	}
	return data, kept, true
}

// Loads and builds all six sections from the data/ sources.
@(private="package", require_results)
load_sections :: proc(allocator := context.allocator) -> (sections: []Blob_Section, ok: bool) {
	words_data, words_count, words_ok := load_words(allocator)
	if !words_ok {
		return nil, false
	}
	patterns_data, patterns_count, patterns_ok := load_patterns(allocator)
	if !patterns_ok {
		delete(words_data, allocator)
		return nil, false
	}
	common_data, common_count, common_ok := load_line_map(COMMON_SUFFIXES_PATH, allocator)
	if !common_ok {
		delete(words_data, allocator)
		delete(patterns_data, allocator)
		return nil, false
	}
	suffix_data, suffix_count, suffix_ok := load_flat_json_map(SUFFIX_PATH, allocator)
	if !suffix_ok {
		delete(words_data, allocator)
		delete(patterns_data, allocator)
		delete(common_data, allocator)
		return nil, false
	}
	autocorrect_data, autocorrect_count, autocorrect_ok := load_flat_json_map(AUTOCORRECT_PATH, allocator)
	if !autocorrect_ok {
		delete(words_data, allocator)
		delete(patterns_data, allocator)
		delete(common_data, allocator)
		delete(suffix_data, allocator)
		return nil, false
	}
	probhat_data, probhat_count, probhat_ok := load_probhat(allocator)
	if !probhat_ok {
		delete(words_data, allocator)
		delete(patterns_data, allocator)
		delete(common_data, allocator)
		delete(suffix_data, allocator)
		delete(autocorrect_data, allocator)
		return nil, false
	}

	sections = make([]Blob_Section, 6, allocator)
	sections[0] = Blob_Section{kind = .Words, entry_count = words_count, data = words_data}
	sections[1] = Blob_Section{kind = .Patterns, entry_count = patterns_count, data = patterns_data}
	sections[2] = Blob_Section{kind = .Common_Suffixes, entry_count = common_count, data = common_data}
	sections[3] = Blob_Section{kind = .Suffix, entry_count = suffix_count, data = suffix_data}
	sections[4] = Blob_Section{kind = .Autocorrect, entry_count = autocorrect_count, data = autocorrect_data}
	sections[5] = Blob_Section{kind = .Probhat, entry_count = probhat_count, data = probhat_data}
	return sections, true
}
