// Builds the roman word corpus from avro_golden.tsv and autocorrect.json.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import njson "onaz:encoding/njson"

@(private)
AVRO_GOLDEN_PATH :: "src/engine/phonetic/testdata/avro_golden.tsv"
@(private)
AUTOCORRECT_PATH :: "data/riti/autocorrect.json"

Corpus :: struct {
	words:     [dynamic]string,
	allocator: mem.Allocator,
}

// Frees all cloned words and the dynamic slice backing the corpus.
corpus_destroy :: proc(c: ^Corpus) {
	if c == nil {
		return
	}
	for w in c.words {
		delete(w, c.allocator)
	}
	delete(c.words)
	c^ = {}
}

// Builds a deduplicated list of ASCII-letter roman words from bundled test data.
@(require_results)
corpus_build :: proc(allocator := context.allocator) -> (c: Corpus, ok: bool) {
	c.allocator = allocator
	c.words.allocator = allocator

	seen := make(map[string]struct{}, 0, allocator)
	defer delete(seen)

	if !load_avro_golden_words(&c, &seen, allocator) {
		corpus_destroy(&c)
		return {}, false
	}
	if !load_autocorrect_words(&c, &seen, allocator) {
		corpus_destroy(&c)
		return {}, false
	}
	return c, true
}

@(private)
is_ascii_letter :: proc(b: byte) -> bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z')
}

@(private)
is_all_ascii_letters :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i in 0 ..< len(s) {
		if !is_ascii_letter(s[i]) {
			return false
		}
	}
	return true
}

@(private, require_results)
corpus_add_unique :: proc(c: ^Corpus, seen: ^map[string]struct{}, word: string, allocator: mem.Allocator) -> bool {
	if len(word) == 0 {
		return true
	}
	if word in seen^ {
		return true
	}
	cloned, cerr := strings.clone(word, allocator)
	if cerr != .None {
		fmt.eprintf("bench: clone word failed: %v\n", cerr)
		return false
	}
	_, aerr := append(&c.words, cloned)
	if aerr != .None {
		delete(cloned, allocator)
		fmt.eprintf("bench: append word failed: %v\n", aerr)
		return false
	}
	seen^[cloned] = {}
	return true
}

@(private, require_results)
load_avro_golden_words :: proc(c: ^Corpus, seen: ^map[string]struct{}, allocator: mem.Allocator) -> bool {
	raw, err := os.read_entire_file(AVRO_GOLDEN_PATH, allocator)
	if err != nil {
		fmt.eprintf("bench: read %s: %s\n", AVRO_GOLDEN_PATH, err)
		return false
	}
	defer delete(raw, allocator)

	text := string(raw)
	for line in strings.split_lines_iterator(&text) {
		input := line
		if tab := strings.index_byte(line, '\t'); tab >= 0 {
			input = line[:tab]
		}
		start := -1
		for i in 0 ..< len(input) {
			if is_ascii_letter(input[i]) {
				if start < 0 {
					start = i
				}
			} else if start >= 0 {
				if !corpus_add_unique(c, seen, input[start:i], allocator) {
					return false
				}
				start = -1
			}
		}
		if start >= 0 {
			if !corpus_add_unique(c, seen, input[start:], allocator) {
				return false
			}
		}
	}
	return true
}

@(private, require_results)
load_autocorrect_words :: proc(c: ^Corpus, seen: ^map[string]struct{}, allocator: mem.Allocator) -> bool {
	raw, err := os.read_entire_file(AUTOCORRECT_PATH, allocator)
	if err != nil {
		fmt.eprintf("bench: read %s: %s\n", AUTOCORRECT_PATH, err)
		return false
	}
	defer delete(raw, allocator)

	doc, perr := njson.parse_bytes(raw, njson.OPTS_DEFAULT, allocator)
	if perr.code != .None {
		fmt.eprintf("bench: parse %s: %s (line %d, col %d)\n", AUTOCORRECT_PATH, perr.msg, perr.line, perr.col)
		return false
	}
	defer njson.document_destroy(&doc)

	if njson.node_kind(&doc, doc.root) != .Object {
		fmt.eprintf("bench: %s: root is not a JSON object\n", AUTOCORRECT_PATH)
		return false
	}

	it := njson.object_iter(&doc, doc.root)
	for {
		key, _, more := njson.object_iter_next(&it)
		if !more {
			break
		}
		if is_all_ascii_letters(key) {
			if !corpus_add_unique(c, seen, key, allocator) {
				return false
			}
		}
	}
	return true
}
