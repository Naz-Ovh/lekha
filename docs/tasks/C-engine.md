# C: Engine

Engine packages are **core**. They never import `core:os`, `core:sys/*`, D-Bus or Wayland, and their key-path procs never allocate. Buffers are allocated once, at creation.

Shared limits (put them in `src/engine/search/limits.odin`, owned by C3a):

```odin
MAX_INPUT_BYTES :: 64    // roman input longer than this is not composed further
MAX_WORD_BYTES  :: 256   // one Bangla candidate, UTF-8
MAX_STATES      :: 16384 // dictionary walk states per suggestion
MAX_WORDS       :: 64    // dictionary words kept per suggestion before ranking
```

### C1a: Avro rule table port
- Owns: `src/engine/phonetic/rules.odin`, `src/engine/phonetic/rules_test.odin`
- Reads: `ref/okkhor/src/parser.rs` (the types only), `ref/okkhor/src/phonetic.rs`
- Depends: A2, B0
- Size: about 1000 LOC of table data, plus small types
- Goal: an exact Odin copy of okkhor's `PHONETIC_PATTERNS`, **in the same order**, with no behaviour.
- Contract:
  ```odin
  Char_Type  :: enum u8 { Vowel, Consonant, Punctuation, Number, Char }
  Match_Kind :: enum u8 { Prefix_Is, Suffix_Is, Prefix_Is_Not, Suffix_Is_Not }
  Match   :: struct { kind: Match_Kind, type: Char_Type, char: u8 } // char is used only when type == .Char
  Rule    :: struct { matches: []Match, replace: string }
  Pattern :: struct { find: string, rules: []Rule, default_replacement: string }
  PATTERNS := [?]Pattern{ ... }   // @(rodata) if the compiler accepts it, otherwise a plain global
  ```
- Steps:
  1. Translate each `Pattern::simple_replace(a, b)` to `{find = a, default_replacement = b}`.
  2. Translate each full `Pattern { find, default_replacement, rules }` field by field.
  3. Map `PrefixIs(Char('x'))` to `{.Prefix_Is, .Char, 'x'}`, and likewise for the other kinds.
  4. Copy every Bangla string byte for byte, including ZWNJ/ZWJ (`\u200c`, `\u200d`) and empty strings.
- Acceptance:
  - `len(PATTERNS) == 289`.
  - The first entry is `psh` → `পশ` and the last is `` ` `` → `""`.
  - The `x` entry has one rule, `[Prefix_Is Punctuation]` → `এক্স`, with default `ক্স`.
- Done: gate passes. The worker reports the count.

### C1b: Avro converter
- Owns: `src/engine/phonetic/convert.odin`, `src/engine/phonetic/convert_test.odin`
- Reads: `ref/okkhor/src/parser.rs`, C1a's `rules.odin`
- Depends: C1a, B1
- Size: about 200 LOC
- Goal: `convert` produces exactly okkhor's `Parser::convert` output.
- Contract: `convert :: proc(input: string, out: []byte) -> (n: int, ok: bool)`. It writes UTF-8 into `out` and returns `ok=false, n=0` if `out` is too small. It never allocates.
- Algorithm (port of `convert_into`):
  1. For each input char, apply `conditional_lowercase`: lowercase it unless its lowercase is one of `o i u d g j n r s t y z`, in which case keep it as typed.
  2. Set `prefix = ' '`. At each position, find the **longest** `find` in `PATTERNS` that is a prefix of the remaining input. A linear scan is fine.
  3. When a pattern is found, `suffix` is the char right after the match, or `' '` at the end.
     - Pick the first rule whose every `Match` holds, otherwise use `default_replacement`.
     - Emit it, set `prefix` to the last char of `find`, and advance past the match.
  4. When no pattern is found, emit the char unchanged, set `prefix` to it, and advance by one char. Treat a non-ASCII char as one rune.
  5. Char classes:
     - vowel = `aeiouAEIOU`
     - consonant = an ASCII letter that is not a vowel
     - punctuation = not an ASCII letter
     - number = an ASCII digit
- Acceptance: **every line** of `testdata/avro_golden.tsv` passes. Load it with `#load` in the accept test. Also: a 1-byte `out` buffer for `"ami"` returns `ok=false`.
- Done: gate passes, with 100% of golden lines.

### C2: Probhat converter
- Owns: `src/engine/fixed/probhat.odin`, `src/engine/fixed/probhat_test.odin`
- Reads: `src/engine/dict/strmap.odin`, `data/riti/Probhat.json`
- Depends: B4
- Size: about 200 LOC
- Goal: map one key press to Probhat output text.
- Contract:
  ```odin
  probhat_lookup :: proc(m: dict.Str_Map, keysym: u32, altgr: bool) -> (text: string, ok: bool)
  ```
- Steps: build the lookup key in a stack buffer, then call `str_map_find`. Return the first value.
  - ASCII letters and digits use `Key_<char>_Normal`, or `Key_<char>_AltGr` when `altgr` is true. Keep the case: `a` and `A` are different keys.
  - ASCII punctuation uses the names below.

    | char | name | char | name | char | name |
    |---|---|---|---|---|---|
    | `&` | Ampersand | `'` | Apostrophe | `*` | Asterisk |
    | `@` | At | `\` | BackSlash | `\|` | Bar |
    | `{` | BraceLeft | `}` | BraceRight | `[` | BracketLeft |
    | `]` | BracketRight | `^` | Circum | `:` | Colon |
    | `,` | Comma | `$` | Dollar | `=` | Equals |
    | `!` | Exclaim | `` ` `` | Grave | `>` | Greater |
    | `#` | Hash | `<` | Less | `-` | Minus |
    | `(` | ParenLeft | `)` | ParenRight | `%` | Percent |
    | `.` | Period | `+` | Plus | `?` | Question |
    | `"` | Quote | `;` | Semicolon | `/` | Slash |
    | `~` | Tilde | `_` | UnderScore | | |

  - Keypad keysyms use these names, with no `Key_` prefix and no `_Normal` suffix:
    - `0xffb0`–`0xffb9` → `Num0`–`Num9`
    - `0xffab` → `NumAdd`
    - `0xffae` → `NumDecimal`
    - `0xffaf` → `NumDivide`
    - `0xffaa` → `NumMultiply`
    - `0xffad` → `NumSubtract`
  - Any other keysym, or a missing key, returns `ok=false`.
- Acceptance: `0` → `০`. For the others, the test writer reads the expected values from `Probhat.json`: `a`, `A`, `;`, `Num5`, AltGr+`0`, and a keysym such as `0xff51` returning `ok=false`.
- Done: gate passes.

### C3a: Input normalisation and pattern segmentation
- Owns: `src/engine/search/limits.odin`, `src/engine/search/segment.odin`, `src/engine/search/segment_test.odin`
- Reads: `ref/upodesh/src/avro/suggest.rs` (`fix_string`, and the first half of `suggest`), `src/engine/dict/strmap.odin`
- Depends: B4
- Size: about 200 LOC
- Contract:
  ```odin
  fix_string :: proc(input: string, out: []byte) -> (n: int, ok: bool)
  Segment :: struct { key: int, start: int, end: int } // key = index into blob.patterns
  segment :: proc(patterns: dict.Str_Map, fixed: string, out: []Segment) -> (count: int, complete: bool)
  ```
- Rules:
  - `fix_string` trims spaces. An `o` or `O` whose previous char is not an ASCII letter (or that starts the input) becomes `O`. Other ASCII letters and digits, and `` ` ``, are lowercased. Every other char is dropped.
  - `segment`: from position `p`, take the longest `L` (from `str_map_max_key_len` down to 1) where `fixed[p:p+L]` is a key, and emit that segment.
    - If no key matches at `p`, stop and return `complete=false`.
    - If `out` is full, stop with `complete=false`.
- Acceptance: every line of `testdata/fix_string_golden.tsv`. `segment("dhn")` gives one segment with key `dhn`. `segment("ami")` gives segments that join back to `ami`.
- Done: gate passes.

### C3b: Dictionary walk
- Owns: `src/engine/search/walk.odin`, `src/engine/search/walk_test.odin`
- Reads: `ref/upodesh/src/avro/suggest.rs`, C3a, `src/engine/dict/trie.odin`, `src/engine/dict/blob.odin`
- Depends: C3a, B1
- Size: about 300 LOC
- Goal: dictionary words matching the input, using upodesh's method, without allocating.
- Contract:
  ```odin
  Walker :: struct { /* fixed arrays: states [MAX_STATES]State, frontier index ranges; private */ }
  walker_run   :: proc(w: ^Walker, b: ^dict.Blob, input: string) -> (word_count: int, truncated: bool) // input = raw roman
  walker_word  :: proc(w: ^Walker, i: int, out: []byte) -> (n: int, ok: bool)  // i in [0, word_count)
  ```
  Callers allocate `Walker` once with `new(Walker)`.
- Algorithm:
  1. `fixed = fix_string(input)`, then `segs = segment(fixed)`.
  2. A state is `{node: dict.Node, parent: i32, piece: string}`. `piece` points into the blob, and the word is rebuilt by following `parent`. The start state is `{ROOT, -1, ""}`.
  3. For each segment, in order:
     - For every value `alt` of the segment's key and every state `s` in the current frontier, if `trie_walk(s.node, alt)` succeeds, add a new state.
     - If the key's flags bit 0 is set **and this is not the first segment**, the new frontier is the old one plus the new states. Otherwise it is only the new states.
     - Then, for every state in the frontier and every key of `common_suffixes`, if `trie_walk` succeeds, append that state to the frontier.
     - If the frontier is empty, stop.
  4. The words are the frontier states where `trie_is_word` holds, de-duplicated by node id, keeping first-seen order, and capped at `MAX_WORDS`.
  5. If `MAX_STATES` is reached, stop expanding and return `truncated=true`.
- Acceptance: every line of `testdata/suggest_golden.tsv` gives exactly that **set** of words (sort both before comparing). `nodi` includes `নদী`.
- Done: gate passes. If golden lines fail, report the failing inputs and the actual output. Do not change the golden file.

### C3c: Suffix join
- Owns: `src/engine/search/suffix.odin`, `src/engine/search/suffix_test.odin`
- Reads: `ref/riti/src/phonetic/suggestion.rs` lines 44–90, C3b
- Depends: C3b
- Size: about 200 LOC
- Goal: dictionary words plus a known suffix (`nodir` → নদীর).
- Contract:
  ```odin
  is_vowel :: proc(r: rune) -> bool  // অআইঈউঊঋএঐওঔঌৡ plus া ি ী ু ূ ৃ ে ৈ ো ৌ (U+0985–U+098B, U+098F, U+0990, U+0993, U+0994, U+098C, U+09E1, U+09BE–U+09C3, U+09C7, U+09C8, U+09CB, U+09CC)
  is_kar   :: proc(r: rune) -> bool  // U+09BE–U+09C3, U+09C7, U+09C8, U+09CB, U+09CC, U+09C4
  suffix_join :: proc(base: string, suffix: string, out: []byte) -> (n: int, ok: bool)
  suffix_run  :: proc(w: ^Walker, b: ^dict.Blob, input: string, emit: proc(word: string, user: rawptr), user: rawptr)
  ```
- Rules:
  - `suffix_join` looks at the last rune of `base` and the first rune of `suffix`:
    - If the base ends in a vowel and the suffix starts with a kar, insert `য়` (U+09AF U+09BC) between them.
    - Otherwise, if the base ends in `ৎ`, replace it with `ত`.
    - Otherwise, if the base ends in `ং`, replace it with `ঙ`.
    - Then append the suffix.
  - `suffix_run`: work on `fixed = fix_string(input)`. If `len(fixed) > 2`, then for each `i` in `1..<len(fixed)`, let `suffix_key = fixed[i:]`. If it is in `blob.suffix`, run `walker_run` on `fixed[:i]` and emit `suffix_join(word, suffix_value)` for each word.
- Acceptance:
  - `suffix_join("নদী", "র")` = `নদীর`.
  - `suffix_join("বাংলাদেশ", "ের")` = `বাংলাদেশের`.
  - `suffix_join("আমি", "ে")` inserts `য়`.
  - `suffix_join("জগৎ", "ের")` = `জগতের`.
  - `suffix_run("nodir")` emits `নদীর`.
- Done: gate passes.

### C3d: Candidate list assembly
- Owns: `src/engine/search/suggest.odin`, `src/engine/search/rank.odin`, `src/engine/search/suggest_test.odin`
- Reads: `PLAN.md` §2.2, C1b, C3b, C3c
- Depends: C1b, C3c, C4a
- Size: about 350 LOC
- Contract:
  ```odin
  Options :: struct { max_candidates: int, show_english: bool, autocorrect: bool }
  Suggester :: struct { /* private: walker_a, walker_b: ^Walker, byte pool, [10]string result */ }
  suggester_create  :: proc(b: ^dict.Blob, allocator := context.allocator) -> ^Suggester
  suggester_destroy :: proc(s: ^Suggester, allocator := context.allocator)
  suggest :: proc(s: ^Suggester, typed: string, pick: string, opts: Options) -> []string // borrowed until the next call; len >= 1
  edit_distance :: proc(a, b: string) -> int  // on runes, with a fixed stack buffer; inputs longer than 64 runes are capped
  ```
- Order (PLAN §2.2), de-duplicated by exact string, keeping the first occurrence:
  1. `convert(typed)`, the exact Avro conversion. **Always index 0.**
  2. `pick`, if it is not empty.
  3. Dictionary words from `walker_run` plus the `suffix_run` words, sorted by `edit_distance(word, exact)` ascending, then by byte length, then by bytes.
  4. If `opts.autocorrect` is set and `typed` is a key in `blob.autocorrect`, then `convert(value)`. The value is roman text such as `.`biDi`, so it must be converted.
  5. If `opts.show_english` is set, the raw `typed`. **Always last.**
  - Truncate to `opts.max_candidates`, clamped to 1–10. When truncating, the English candidate keeps the last slot.
- Acceptance:
  - `typed="nodir"` gives `[নদির, …contains নদীর…, nodir]`.
  - `typed="ami"` with `pick="আমী"` gives index 1 = `আমী`.
  - `max_candidates=2, show_english=true` gives `[exact, typed]`.
  - Index 0 is always `convert(typed)`.
- Done: gate passes. A test with a tracking allocator shows `suggest` performs 0 allocations after creation.

### C4a: Picks store (core)
- Owns: `src/store/picks.odin`, `src/store/picks_test.odin`
- Reads: `PLAN.md` §2.4
- Depends: A2
- Size: about 300 LOC
- Contract:
  ```odin
  PICKS_MAX :: 10_000
  PICK_KEY_MAX :: 64
  PICK_VAL_MAX :: 256
  Picks :: struct { /* fixed arrays plus an open-addressing index of 16384 slots; private */ }
  picks_create  :: proc(allocator := context.allocator) -> ^Picks
  picks_destroy :: proc(p: ^Picks, allocator := context.allocator)
  picks_get     :: proc(p: ^Picks, key: string) -> (val: string, ok: bool) // borrowed; also refreshes the LRU stamp
  picks_put     :: proc(p: ^Picks, key, val: string) -> bool // false if too long; evicts the least recently used when full
  picks_dirty   :: proc(p: ^Picks) -> bool
  picks_encode  :: proc(p: ^Picks, allocator := context.allocator) -> []byte // clears dirty
  picks_decode  :: proc(p: ^Picks, data: []byte) -> bool  // false on any malformed input, leaving p empty
  ```
- File format: magic `LKPICKS1`, `u32 count`, then per entry `u8 key_len, key, u16 val_len, val, u32 stamp`.
- Acceptance: put/get round trip. Over-long keys are rejected. With 10 001 puts, the oldest entry is evicted. Encode/decode round trip. Every truncation of an encoded blob decodes to false and never panics. No allocation in `picks_get` or `picks_put`.
- Done: gate passes.

### C4b: Picks file, crash-safe (Linux)
- Owns: `src/sys/paths_linux.odin`, `src/sys/atomic_linux.odin`, `src/sys/sys_test.odin`
- Reads: `.agents/docs/ODIN_PATTERNS.md` (the atomic save pattern), `/usr/local/Odin/core/os/`
- Depends: C4a
- Size: about 250 LOC
- Contract (`package sys`, each file `#+build linux`):
  ```odin
  data_dir   :: proc(allocator := context.allocator) -> (string, bool) // $XDG_DATA_HOME/lekha or ~/.local/share/lekha
  config_dir :: proc(allocator := context.allocator) -> (string, bool) // $XDG_CONFIG_HOME/lekha or ~/.config/lekha
  read_file  :: proc(path: string, max_bytes: int, allocator := context.allocator) -> (data: []byte, err: os.Error)
  write_atomic :: proc(path: string, data: []byte) -> os.Error // mkdir -p (0700), write path.tmp, fsync, rename, fsync the dir
  ```
- Acceptance: `write_atomic` then `read_file` round trip in a temp dir. A file larger than `max_bytes` gives an error. When the env vars are unset, the paths fall back under `$HOME`.
- Done: gate passes.

### C5a: Session, typing, Backspace and Escape
- Owns: `src/engine/session/session.odin`, `src/engine/session/keys.odin`, `src/engine/session/session_test.odin`
- Reads: `PLAN.md` §2.3 and §3, C2, C3d, C4a
- Depends: C3d, C2
- Size: about 350 LOC
- Contract (copy exactly):
  ```odin
  Layout :: enum u8 { Avro, Probhat }
  Mod  :: enum u8 { Shift, Ctrl, Alt, Super, AltGr }
  Mods :: bit_set[Mod; u8]
  Key  :: struct { keysym: u32, mods: Mods, pressed: bool }
  Options :: struct { layout: Layout, max_candidates: int, show_english: bool, autocorrect: bool, remember_picks: bool }
  Output :: struct { handled: bool, commit: string, preedit: string, cands: []string, selected: int, pass_key: bool }
  Session :: struct { /* private */ }
  session_create  :: proc(b: ^dict.Blob, picks: ^store.Picks, opts: Options, allocator := context.allocator) -> ^Session
  session_destroy :: proc(s: ^Session, allocator := context.allocator)
  session_set_options :: proc(s: ^Session, opts: Options)
  session_key       :: proc(s: ^Session, k: Key) -> Output
  session_focus_out :: proc(s: ^Session) -> Output // commit the highlighted candidate if composing
  session_reset     :: proc(s: ^Session)           // drop without committing
  ```
  Keysym constants, in `keys.odin`:
  - `KEY_BACKSPACE :: 0xff08`, `KEY_TAB :: 0xff09`, `KEY_RETURN :: 0xff0d`, `KEY_ESCAPE :: 0xff1b`
  - `KEY_LEFT :: 0xff51`, `KEY_UP :: 0xff52`, `KEY_RIGHT :: 0xff53`, `KEY_DOWN :: 0xff54`
  - `KEY_KP_ENTER :: 0xff8d`, `KEY_SPACE :: 0x20`
- This card covers:
  - **Release events** (`pressed=false`): `handled=false`.
  - **Ctrl, Alt or Super held:** if composing, commit the highlighted candidate and `pass_key=true`; otherwise `handled=false`.
  - **Avro composing chars:** ASCII letters, digits and `` . , : ^ $ ` ``. Each one appends to `typed`, unless that would exceed `MAX_INPUT_BYTES`, in which case the key is ignored but handled. Then call `suggest`, set `selected=0`, and output `preedit=cands[0]` with the list.
  - **Backspace while composing:** remove the last char of `typed`. If `typed` becomes empty, output an empty preedit and nil cands and end composing. Otherwise recompute.
  - **Backspace not composing:** `handled=false`.
  - **Escape while composing:** reset; output an empty preedit and nil cands, with `handled=true`.
  - **Probhat layout:** `probhat_lookup` gives `commit=text, handled=true`. When the lookup fails, `handled=false`. Probhat never composes.
- Acceptance: a table test for each bullet above, including that `ami` → preedit `আমি` and cands[0] == `আমি`.
- Done: gate passes. A tracking allocator shows 0 allocations inside `session_key`.

### C5b: Session, navigation and commit keys
- Owns: `src/engine/session/navigate.odin`, `src/engine/session/navigate_test.odin`
- Reads: `PLAN.md` §2.3, C5a
- Depends: C5a
- Size: about 200 LOC
- Rules while composing:
  - **Left or Up:** `selected = (selected - 1 + n) % n`. **Right or Down:** `(selected + 1) % n`. Output the preedit for the new selection and the list, with `handled=true`.
  - **Space:** commit `cands[selected]`, set `pass_key=true`, and end composing.
  - **Return or KP_Enter:** commit `cands[selected]` and set `pass_key = ENTER_PASSES`, where `ENTER_PASSES :: true` (PLAN PENDING; the orchestrator sets this constant). End composing.
  - **Any other non-composing key** (Tab, `!`, `?`, F-keys and so on): commit the highlighted candidate and set `pass_key=true`.
  - **On every commit:** when `remember_picks` is on and `selected != 0`, call `picks_put(typed, cands[selected])`.
- Rules while not composing: arrows, Space, Return and other keys give `handled=false`.
- Acceptance: a table test for each rule, wrap-around in both directions, and that a pick is stored only when `selected != 0`.
- Done: gate passes, with 0 allocations in `session_key`.

### C6a: Config parse and validate
- Owns: `src/config/config.odin`, `src/config/config_test.odin`
- Reads: `PLAN.md` §2.5, `vendor/onaz/lib/encoding/toml/README.md` and its public procs
- Depends: A2
- Size: about 250 LOC
- Contract:
  ```odin
  Orientation :: enum u8 { Horizontal, Vertical }
  Config :: struct { avro: bool, probhat: bool, orientation: Orientation, max_candidates: int, show_english: bool, autocorrect: bool, remember_picks: bool }
  DEFAULT :: Config{ avro = true, probhat = false, orientation = .Horizontal, max_candidates = 10, show_english = true, autocorrect = true, remember_picks = true }
  Warning :: struct { key: string, reason: string } // both are static strings or slices of the input text
  Parse_Result :: struct { config: Config, warnings: [16]Warning, warning_count: int }
  config_parse :: proc(text: string, allocator := context.allocator) -> Parse_Result
  ```
- Rules:
  - A missing key keeps its default.
  - A wrong type, an out-of-range `max_candidates` (outside 1–10) or an unknown `orientation` gives a warning and keeps the default.
  - Invalid TOML gives `DEFAULT` with one warning, `key = ""`.
  - Unknown keys give a warning.
  - Free every temporary allocation before returning.
- Acceptance:
  - An empty text gives `DEFAULT`.
  - The full example from PLAN §2.5 parses exactly.
  - `max_candidates = 99` gives a warning and 10.
  - `orientation = "diagonal"` gives a warning.
  - Broken TOML gives `DEFAULT` with one warning.
- Done: gate passes with no leaks.

### C6b: Config file watcher (inotify)
- Owns: `src/sys/watch_linux.odin`, `src/sys/watch_test.odin`
- Reads: `/usr/local/Odin/core/sys/linux/` (inotify procs), `.agents/docs/ODIN_PATTERNS.md` (the epoll section)
- Depends: C6a, C4b
- Size: about 150 LOC
- Contract:
  ```odin
  Watcher :: struct { /* private */ }
  watch_open  :: proc(dir: string, file_name: string) -> (w: Watcher, ok: bool) // watches the DIRECTORY for create, modify, move-to and delete of file_name
  watch_fd    :: proc(w: Watcher) -> linux.Fd   // for epoll
  watch_drain :: proc(w: ^Watcher) -> (changed: bool) // reads every pending event without blocking; true if file_name was affected
  watch_close :: proc(w: ^Watcher)
  ```
- Acceptance: in a temp dir, writing the file and then draining gives true. Writing another file gives false. An atomic replace (write a tmp file, then rename) gives true.
- Done: gate passes.
