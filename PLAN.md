# Lekha (লেখা) execution plan

Lekha is a Bangla input method for Linux on Wayland, written in Odin on the onaz collection (`vendor/onaz`).
It ships as a single binary named `lekha`. GNOME uses it through IBus, and KDE uses it through KWin directly.

Status: the spec is final. Last updated 2026-12-22.

## 1. Goals

- **Instant typing.** One key press, from the key event to the preedit and candidates being sent, takes under 1 ms at p99. It allocates nothing on the heap.
- **Fast and lean.** Startup is under 50 ms, idle memory is 8 MB or less, and peak memory is 12 MB or less. Both are measured, never estimated.
- **Easy setup on any distro.** The `lekha` binary handles its own installation and desktop configuration. `lekha doctor` lists what is missing and prints the exact install command.
- **Predictable typing.** The first candidate is always exactly what Avro produces from the typed letters. Lekha never silently changes what the user typed.

Non-goals: X11, Fcitx5, Sway/Hyprland (later), Windows, macOS, a settings GUI, mouse selection in the popup, and number keys selecting candidates.

## 2. User-visible behaviour

### 2.1 Layouts

| Layout | Default | Notes |
|---|---|---|
| Avro Phonetic | on | Roman letters become Bangla, with candidates. |
| Probhat | off | Fixed layout. Each key maps directly to a character, and there is no popup. |

Each enabled layout appears as its own input source in the desktop's own switcher, for example "Bangla (Lekha Avro)". Users switch between them, and back to English, with the OS switcher, such as Super+Space on GNOME. Lekha has no toggle key of its own. Layouts are turned on and off in `config.toml`, and `lekha setup` applies the change.

### 2.2 The candidate list (Avro)

The list is built in this order, with duplicates removed:

| Position | Candidate | Example for `nodir` |
|---|---|---|
| 0 | **The exact Avro conversion.** This is always present and always highlighted when the word starts. | নদির |
| next | The candidate the user picked last time for this exact input, if any | নদীর |
| next | Dictionary matches and suffix matches (dictionary word plus ending), best first | নদীর, … |
| next | The autocorrect match, if any. It is only listed, never applied automatically. | |
| last | The raw roman text, so English can be typed without switching | nodir |

- The list holds at most 10 candidates by default (`max_candidates`, 1–10). It is **horizontal** by default (`orientation`).
- Candidates are labelled `0 1 2 … 9`. The labels are display only. Digit keys type Bangla digits, following the Avro rules.
- The preedit, which is the underlined text in the app, always shows the highlighted candidate.

### 2.3 Keys while composing

| Key | Action |
|---|---|
| a letter or other Avro input character | Append it to the typed text, recompute the list, and highlight position 0. |
| `←` or `↑` | Highlight the previous candidate, wrapping around. The preedit follows. |
| `→` or `↓` | Highlight the next candidate, wrapping around. The preedit follows. |
| `Space` | Commit the highlighted candidate, then pass Space to the app. |
| `Enter` | Commit the highlighted candidate **only**. Enter is not passed to the app, so a second Enter makes the new line or sends the message. |
| `Escape` | Cancel: drop the preedit and type nothing. Escape is not passed to the app. |
| `Backspace` | Remove the last typed character and recompute. When the typed text becomes empty, end the session. |
| any other key | Commit the highlighted candidate, then pass the key to the app. |
| focus leaves the field | Commit the highlighted candidate (IBus `PREEDIT_COMMIT` mode). |

With no word in progress, every key passes through untouched, except Avro input characters, which start a word. Key combinations using Ctrl, Alt or Super always pass through.

### 2.4 Remembered picks

When the user commits a candidate other than position 0, Lekha records it against the exact typed input. The next time the same input is typed, that pick is listed second (see 2.2).
- The store keeps at most 10 000 entries and evicts the least recently used.
- It is saved crash-safe (write, flush, rename) to `~/.local/share/lekha/picks.bin`. The save happens at most once every 5 seconds and on shutdown.

### 2.5 Settings: `~/.config/lekha/config.toml`

```toml
[layouts]
avro = true
probhat = false

[candidates]
orientation = "horizontal"   # or "vertical"
max_candidates = 10          # 1..10
show_english = true          # the raw roman candidate in the last position
autocorrect = true           # list the autocorrect match
remember_picks = true
```

- A missing file or a missing key means the default value.
- An invalid value is logged and replaced by its default. It never causes a crash.
- The running engine reloads the file when it changes, watching it with inotify inside its event loop. Layout on/off changes need `lekha setup`, because they change what is registered.

### 2.6 Command line

| Command | Purpose |
|---|---|
| `lekha setup [--system] [--dry-run]` | Register Lekha with the current desktop and enable the configured layouts. Each change is printed. `--system` installs system-wide with sudo. `--dry-run` prints the changes without applying them. |
| `lekha remove [--system] [--dry-run]` | Undo everything `setup` did. |
| `lekha doctor` | Check the session (it must be Wayland), the desktop, IBus or KWin, and the required libraries. For each problem it prints the exact fix command for apt, dnf, pacman or zypper. |
| `lekha licenses` | Print the licenses of Lekha and its bundled data. |
| `lekha version` | Print the version. |
| `lekha ibus` | Internal. ibus-daemon starts this to run the GNOME backend. |
| `lekha kwin` | Internal. KWin starts this to run the KDE backend. |

## 3. Architecture

```
lekha/
  cmd/lekha/            main package: subcommand dispatch only
  src/                  collection `lekha:` (-collection:lekha=src)
    engine/             sans-I/O, no OS code (core packages)
      phonetic/         Avro Phonetic converter (ported from okkhor)
      fixed/            Probhat key map
      dict/             reader for the compiled, embedded dictionary blob
      search/           phonetic pattern trie walk (upodesh method), plus suffix and autocorrect
      session/          composing state machine (2.2–2.4); emits Output values
    config/             parse and validate config.toml into a Config struct (core)
    store/              picks store (core): LRU, encode/decode
    sys/                Linux only: XDG paths, crash-safe file write, inotify watcher
    backend/ibus/       GNOME: IBus Factory and Engine over onaz:platform/linux/dbus
    backend/kwin/       KDE: zwp_input_method_v1 plus an input-panel popup drawn with onaz:gfx/text
    desktop/            setup, remove, doctor: GNOME, KDE, distro detection
  tools/gate/           `just check` / `just test` (adapted from onaz tools/gate)
  tools/dictc/          build time: data/ sources compiled to build/dict.bin, embedded with #load
  tools/bench/          key-latency, allocation, startup and RSS benchmark
  tools/pack/           .deb, .rpm, Arch package and install.sh via onaz:pack
  data/                 third-party sources, unmodified, plus NOTICE
  install/              templates: IBus component XML, KWin input-method .desktop
```

**Isolation rules:**
- `engine/*`, `config` and the core part of `store` never import an OS, D-Bus or Wayland package.
- `backend/ibus` and `backend/kwin` never import each other. Each imports only `engine/session`, `config`, `store` and onaz.
- `cmd/lekha` is a `switch` over the subcommand that calls one backend's `run`. There are no procedure-pointer tables.

**Engine contract.** Backends drive the session, and the session never calls back into a backend:

```odin
Key :: struct { keysym: u32, mods: Mods, pressed: bool }
Output :: struct {
	handled:   bool,      // false: the backend passes the key on to the app
	commit:    string,    // text to commit first, which may be empty
	preedit:   string,    // the new preedit; empty means hide it
	cands:     []string,  // the new list; nil means hide it
	selected:  int,
	pass_key:  bool,      // after committing, also send the key to the app (Space, Enter, others)
}
session_key :: proc(s: ^Session, k: Key) -> Output   // allocation-free; returned slices are borrowed until the next call
```

## 4. Data

`tools/dictc` reads `data/` and writes one blob, `build/dict.bin`, containing the word trie, phonetic patterns, suffixes and autocorrect entries. The blob is embedded with `#load`. Nothing is parsed at runtime.


| Data | Source | License |
|---|---|---|
| Avro rules and golden tests | okkhor `src/phonetic.rs`, `tests/tests.rs` (419 asserts) | MIT |
| Word list and phonetic patterns | upodesh `data/source-words.txt` (159k words), `data/preprocessed-patterns.json` | MIT |
| Suffixes, autocorrect | riti `data/suffix.json` (737 entries), `data/autocorrect.json` | MPL-2.0, kept as unmodified data files |

Each source is pinned by commit in `data/NOTICE`. Ported logic keeps its MIT notice in the file header and in `lekha licenses`. Lekha's own code is zlib.

## 5. Desktop integration

### GNOME (tested on the user's Ubuntu 26.10, GNOME, Wayland)
- `setup` installs the IBus component XML: per user if IBus reads a per-user location, otherwise with `--system`. Phase A settles which.
- It then restarts IBus and adds `('ibus', 'lekha-avro')` (and `lekha-probhat` if enabled) to `org.gnome.desktop.input-sources`.
- ibus-daemon starts `lekha ibus`. Lekha exports `org.freedesktop.IBus.Factory` and one Engine object per session, and sends `CommitText`, `UpdatePreeditText`, `UpdateLookupTable` and `HideLookupTable`. GNOME Shell draws the popup.

### KDE (written and statically checked only; the user cannot test it)
- `setup` installs `lekha-kwin.desktop` and sets `kwinrc [Wayland] InputMethod` to it, then asks KWin to reconfigure over D-Bus.
- `lekha kwin` binds `zwp_input_method_v1`, takes the keyboard through `grab_keyboard` (the keymap arrives as an fd and goes to onaz xkb), and sends `preedit_string` and `commit_string`.
- It draws the candidate list into an shm buffer on a `zwp_input_panel_surface_v1` overlay panel, using onaz `gfx/text` (HarfBuzz/FreeType/fontconfig via dlopen).
- The new Wayland protocol files go into `vendor/onaz` on its `lekha` branch.

## 6. Tasks

The tasks are split into small cards for cheap workers in [`docs/tasks/`](docs/tasks/README.md). That file holds the worker rules, the report format, the wave order and the card index. Every card names its owned files, exact contracts, acceptance tests and done condition.

User checks: **U1** (D5, the IBus spike), **U2** (D6, real typing), **U3** (G3, packages).

## 7. Working method

- **One card per worker run.** Workers follow the rules in `docs/tasks/README.md`.
- **Two workers per card with acceptance tests.** A test writer writes the frozen `*_accept_test.odin` from the card, and the orchestrator reviews it. A separate implementer then makes it pass. Different workers make different mistakes, so one catches the other.
- **Golden data comes from upstream tests,** extracted by the orchestrator (B1). Workers never invent expected outputs.
- **The orchestrator reviews every diff** against its card and re-runs `just check` and `just test` before accepting it. A rejected card goes back with the exact failure.
- **Model:** the worker model is chosen by the user. It is never switched or upgraded without asking (see `.agents/memory/MEMORY.md`).
- **Commits** happen only when the user asks.
- **onaz changes** are made only on `vendor/onaz` branch `lekha`.

## 8. Risks

| Risk | Mitigation |
|---|---|
| The IBus wire format is undocumented | T1 runs first. Verify against the IBus source and record OpenBangla's traffic with `dbus-monitor` (the user runs it). |
| IBus has no per-user component path | Fall back to `setup --system`. T1 records the finding. |
| The KDE code cannot be tested | Keep it isolated; build it statically; review it line by line against the protocol XML; mark it untested in the README. |
| Suggestions are worse than OpenBangla's | Use the same word data and the same algorithm family. Compare the top 3 on a fixed list of words. |

## 9. Decisions

Recorded from the Q&A sessions of 2026-12-21 and 2026-12-22:
- **Name and repo:** the name is lekha, in a standalone repo with onaz in `vendor/onaz` as a submodule.
- **License:** plain zlib. Third-party data keeps its own license.
- **onaz changes:** made only in `vendor/onaz` on its `lekha` branch. The user merges them upstream. Other onaz checkouts are never touched.
- **Desktops:** GNOME, tested by the user. KDE is written and statically checked only.
- **Binary:** one binary, `lekha`, with subcommands. Desktop-specific code lives in separate packages that never import each other.
- **KDE path:** native `input-method-v1` with Lekha's own popup. The IBus route on KDE is not used.
- **Layouts:** Avro Phonetic (on) and Probhat (off). Each appears as a separate input source and can be switched on or off in the config.
- **Candidates:** the exact Avro conversion is always first and highlighted, and autocorrect is never applied automatically. The list is horizontal, holds up to 10, and is labelled 0–9 for display only.
- **Selection:** arrows only. `←`/`↑` select the previous candidate and `→`/`↓` the next.
- **Keys:** Space commits and inserts a space. Escape cancels. Enter only commits (a second press reaches the app).
- **Data:** okkhor (Avro rules and tests), upodesh (word list and patterns), and riti (suffix, autocorrect and Probhat). All are used freely; their licenses and credits are kept in `data/NOTICE` and `lekha licenses`.
- **Features in v1:** autocorrect (listed only), suffix handling, remembered picks across restarts, and the raw English candidate in the last position.
- **Switching:** each desktop's own input switcher. There is no Lekha toggle key.
- **Settings:** the TOML file only.
- **Setup:** `lekha setup` applies the changes and prints each one; it also has `--dry-run`, and `lekha remove` undoes it. Installation is per user by default, with `--system` available.
- **Packaging:** `.deb`, `.rpm`, an Arch package and `install.sh`, built with onaz:pack.
