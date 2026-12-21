# B: Data

All binary formats are **little-endian**. Every offset and length is a `u32` unless stated. Readers must validate every offset and length against the slice length before using it, using checked arithmetic. A bad blob returns an error and never panics.

### B0: Reference sources, `data/` and NOTICE (O)
The orchestrator does this card.
- `ref/` holds pinned clones of okkhor, upodesh, riti and the IBus source. It is read-only, gitignored and never compiled.
- `data/` holds unmodified copies, which are committed:
  - `data/okkhor/LICENSE.TXT`
  - `data/upodesh/{LICENSE,source-words.txt,preprocessed-patterns.json,source-common-patterns.txt}`
  - `data/riti/{LICENSE,suffix.json,autocorrect.json,Probhat.json}`
- `data/NOTICE` lists each source with its URL, commit and license.

### B1: Golden test data (O)
The orchestrator extracts these mechanically from the upstream tests:
- `src/engine/phonetic/testdata/avro_golden.tsv`: `input<TAB>expected` per line, from okkhor `tests/tests.rs`.
- `src/engine/search/testdata/suggest_golden.tsv`: `input<TAB>word1|word2|…` (a sorted set), from upodesh's tests.
- `src/engine/search/testdata/fix_string_golden.tsv`, from upodesh `test_fix_string`.

### B2: String-map section format, writer and reader
- Owns: `tools/dictc/strmap_write.odin`, `src/engine/dict/strmap.odin`, `src/engine/dict/strmap_test.odin`
- Reads: this card, `AGENTS.md`
- Depends: A2
- Size: about 350 LOC
- Goal: a sorted map from a string key to zero or more string values, with a flags field, readable without allocating.
- Format:
  ```
  u32 entry_count
  entry[entry_count]   (16 bytes each, sorted by key bytes ascending; no duplicate keys)
      u32 key_off      (into the pool)
      u16 key_len
      u16 flags        (bit 0 = entire_block_optional; other bits 0)
      u32 val_first    (index into value[])
      u32 val_count
  u32 value_count
  value[value_count]   (8 bytes each)
      u32 off          (into the pool)
      u32 len
  u32 pool_len
  u8  pool[pool_len]   (UTF-8 bytes)
  ```
- Contract (reader, `package dict`):
  ```odin
  Error :: enum u8 { None, Truncated, Bad_Magic, Bad_Version, Bad_Section, Bad_Order }
  Str_Map :: struct { /* private fields only */ }
  str_map_open      :: proc(data: []byte) -> (m: Str_Map, err: Error)  // validates all bounds and sort order
  str_map_find      :: proc(m: Str_Map, key: string) -> (index: int, ok: bool) // binary search
  str_map_key       :: proc(m: Str_Map, index: int) -> string
  str_map_flags     :: proc(m: Str_Map, index: int) -> u16
  str_map_val_count :: proc(m: Str_Map, index: int) -> int
  str_map_val       :: proc(m: Str_Map, index: int, j: int) -> string
  str_map_len       :: proc(m: Str_Map) -> int
  str_map_max_key_len :: proc(m: Str_Map) -> int   // computed once in str_map_open
  ```
  The returned strings point into `data`. Nothing allocates.
- Contract (writer, `package main` in `tools/dictc`):
  ```odin
  Str_Entry :: struct { key: string, flags: u16, vals: []string }
  str_map_build :: proc(entries: []Str_Entry, allocator := context.allocator) -> (out: []byte, ok: bool) // sorts a copy; false on a duplicate key
  ```
- Steps: write the writer first, then the reader. Put the writer's round-trip tests in the reader's test file by copying the small writer proc into a `@(private)` test helper. Packages cannot import `tools/`.
- Tests (own): round-trip with 0 entries, 1 entry, an entry with 0 values, unicode keys, and flags. Every truncation of a valid blob (each length from 0 to n−1) returns `Truncated` or `Bad_Section` and never panics. An unsorted blob returns `Bad_Order`.
- Done: gate passes.

### B3: Trie section format, writer and reader
- Owns: `tools/dictc/trie_write.odin`, `src/engine/dict/trie.odin`, `src/engine/dict/trie_test.odin`
- Reads: this card, `src/engine/dict/strmap.odin` (for `Error` only)
- Depends: A2 (and B2 for `Error`; if B2 is not merged yet, stop and report)
- Size: about 300 LOC
- Goal: a word trie over runes, walkable one rune at a time with no allocation.
- Format:
  ```
  u32 node_count
  node[node_count]  (12 bytes each)
      u32 rune         (codepoint; the root has 0)
      u32 first_child  (index of the first child)
      u16 child_count
      u16 flags        (bit 0 = a word ends here)
  ```
  Node 0 is the root. The children of a node are contiguous at `[first_child, first_child+child_count)` and sorted by `rune` ascending. Lay nodes out breadth-first.
- Contract (reader, `package dict`):
  ```odin
  Trie :: struct { /* private */ }
  Node :: distinct u32
  ROOT :: Node(0)
  trie_open    :: proc(data: []byte) -> (t: Trie, err: Error) // validates child ranges are in bounds and sorted
  trie_step    :: proc(t: Trie, n: Node, r: rune) -> (child: Node, ok: bool) // binary search over the children
  trie_walk    :: proc(t: Trie, n: Node, s: string) -> (end: Node, ok: bool)  // steps through each rune of s; ok=false at the first miss
  trie_is_word :: proc(t: Trie, n: Node) -> bool
  trie_node_count :: proc(t: Trie) -> int
  ```
- Contract (writer): `trie_build :: proc(words: []string, allocator := context.allocator) -> (out: []byte, ok: bool)`. Duplicate words are fine. An empty word is ignored.
- Tests (own):
  - Build from {"আম", "আমি", "আমার", "নদী"}. `trie_walk(ROOT, "আমি")` ends at a word node. "আ" is not a word. "আমা" walks but is not a word. "নদি" fails.
  - Every truncation of the blob returns an error.
- Done: gate passes.

### B4: Blob container and `tools/dictc`
- Owns: `tools/dictc/main.odin`, `tools/dictc/blob_write.odin`, `tools/dictc/sources.odin`, `src/engine/dict/blob.odin`, `src/engine/dict/blob_test.odin`, `src/engine/dict/embedded.odin`; `justfile` (add a `dict` recipe only)
- Reads: this card, B2, B3, the `data/` files, `vendor/onaz/lib/encoding/njson/README.md`
- Depends: B0, B2, B3
- Size: about 450 LOC
- Goal: one `build/dict.bin` holding every section, embedded into the binary.
- Container format:
  ```
  u8[8] magic = "LEKHADB1"
  u32   version = 1
  u32   section_count
  section[section_count]  (12 bytes: u32 kind, u32 offset from file start, u32 length)
  ```
- Contract (`package dict`):
  ```odin
  Section_Kind :: enum u32 { Words = 1, Patterns = 2, Common_Suffixes = 3, Suffix = 4, Autocorrect = 5, Probhat = 6 }
  Blob :: struct { words: Trie, patterns, common_suffixes, suffix, autocorrect, probhat: Str_Map }
  blob_open :: proc(data: []byte) -> (b: Blob, err: Error) // every section must be present exactly once
  EMBEDDED :: #load("../../../build/dict.bin")   // in embedded.odin
  ```
- Mapping from sources to sections (in `sources.odin`, parsed with `onaz:encoding/njson`):

  | Section | Source | Key | Values |
  |---|---|---|---|
  | Words | `data/upodesh/source-words.txt` | one word per line, trimmed; skip empty lines | (trie) |
  | Patterns | `data/upodesh/preprocessed-patterns.json` | the object key | `transliterate[]`; flags bit 0 if `entireBlockOptional` is true |
  | Common_Suffixes | `data/upodesh/source-common-patterns.txt` | one per line | none |
  | Suffix | `data/riti/suffix.json` | the object key | [value] |
  | Autocorrect | `data/riti/autocorrect.json` | the object key | [value] |
  | Probhat | `data/riti/Probhat.json`, object `layout` (203 keys) | the key verbatim, e.g. `Key_a_Normal`, `Key_A_AltGr`, `Key_Semicolon_Normal`, `Num0`, `NumAdd` | [value]; skip an empty value |
- Steps:
  1. `tools/dictc` takes `-out:<path>` (default `build/dict.bin`). It prints each section's entry count and byte size, and exits non-zero on any error.
  2. Add the `justfile` recipe `dict` (`odin run tools/dictc ...`). Make `check`, `test` and `build` depend on `dict`, because `embedded.odin` needs `build/dict.bin` to compile.
- Tests (own): `blob_open(EMBEDDED)` succeeds, `trie_walk(words, "নদী")` is a word, `str_map_find(patterns, "e")` is found with 8 values, and a corrupted magic gives `Bad_Magic`.
- Done: gate passes. The sizes are printed in the report.
