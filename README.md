<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/lekha-readme-dark.svg">
  <img src="docs/brand/lekha-readme.svg" alt="Lekha. Type lekha, get লেখা, every time. Fast Bangla typing for Linux, ready in one command." width="100%">
</picture>

# Lekha (লেখা)

Lekha is a fast, low-memory Bangla input method for Linux on Wayland. It is written in Odin on the [onaz](vendor/onaz) collection and ships as a single binary named `lekha`.

- **GNOME (Wayland):** integrates through IBus. Tested target: Ubuntu 26.10.
- **KDE (Wayland):** native `zwp_input_method_v1` backend with an overlay candidate panel. Written and statically checked only; untested on KDE hardware.

## Install

### From a package

Build outputs live in `build/pkg/` after `just pack`:

- **Debian / Ubuntu:** `sudo apt install ./build/pkg/lekha_0.1.0-1_amd64.deb`
- **Fedora / RHEL:** `sudo dnf install ./build/pkg/lekha-0.1.0-1.x86_64.rpm`
- **Arch Linux:** `sudo pacman -U ./build/pkg/lekha-0.1.0-1-x86_64.pkg.tar.zst`

Then run `lekha setup`.

### Using `install.sh`

From a GitHub release, download `install.sh` and `lekha-linux-amd64` into the same folder, then run:

```sh
sh install.sh
```

From a local build, after `just pack`:

```sh
./build/pkg/install.sh          # per-user install to ~/.local/bin/lekha
./build/pkg/install.sh --system # system install to /usr/bin/lekha (uses sudo)
```

### From source

Requirements: Odin (`dev-2026-12+`) and `just`.

```sh
just check     # vet and type-check all 16 packages
just test      # run all 11 test suites with memory tracking
just build     # build build/lekha (debug)
just release   # build build/lekha (-o:speed -lto:thin -min-link-libs)
just pack      # build .deb, .rpm, .pkg.tar.zst, and install.sh
```

See [docs/manual-install.md](docs/manual-install.md) for manual IBus installation steps.

## Setup, remove, and doctor

```sh
lekha setup [--system] [--dry-run]   # register Lekha with GNOME or KDE
lekha remove [--system] [--dry-run]  # undo everything setup did
lekha doctor                         # check session, desktop, fonts, and libraries
lekha licenses                       # print Lekha and bundled data licenses
lekha version                        # print version
```

IBus 1.5.34 has no per-user component directory, so GNOME component XML is always installed to `/usr/share/ibus/component/lekha.xml` using `sudo` when not root.

Switch between English and Lekha layouts using your desktop's input switcher (for example, `Super+Space` on GNOME). Lekha has no toggle hotkey of its own.

## Typing

### Avro Phonetic (default: on)

Position `0` is always the exact Avro conversion and is highlighted when a word starts.

- `←` / `↑` — highlight the previous candidate (wraps around).
- `→` / `↓` — highlight the next candidate (wraps around).
- `Space` — commit the highlighted candidate and insert a space.
- `Enter` — commit the highlighted candidate only.
- `Escape` — cancel and clear the preedit.
- `Backspace` — delete the last typed character and recompute.
- Any other key — commit the highlighted candidate, then pass the key to the app.

Labels `0`–`9` are display only. Digit keys type Bangla digits following Avro rules. Remembered picks are stored crash-safely in `~/.local/share/lekha/picks.bin` (LRU, max 10,000 entries, saved every 5 seconds and on shutdown).

### Probhat (default: off)

Fixed layout with direct key mapping and no popup. Enable it in `config.toml` and re-run `lekha setup`.

## Configuration

`~/.config/lekha/config.toml` (all keys are optional; defaults shown):

```toml
[layouts]
avro = true
probhat = false

[candidates]
orientation = "horizontal"   # or "vertical"
max_candidates = 10          # 1..10
show_english = true          # raw roman text in the last position
autocorrect = true           # list autocorrect match (never auto-applied)
remember_picks = true
```

Candidate and behaviour changes reload live via `inotify`. Layout toggles require re-running `lekha setup`.

## Desktops

| Desktop | Backend | Status |
|---|---|---|
| GNOME (Wayland) | `lekha ibus` (`org.freedesktop.IBus.Factory` / `Engine`) | Ready for desktop testing |
| KDE (Wayland) | `lekha kwin` (`zwp_input_method_v1` + `zwp_input_panel_v1`) | Statically checked only (untested on hardware) |

`backend/ibus` and `backend/kwin` are completely isolated and never import each other.

## Performance

Measured with `just bench` (`-o:speed`) across 5,493 words (49,129 key events):

| Metric | Measured | Budget |
|---|---:|---:|
| Startup (`blob_open` + `picks_create` + `session_create`) | `3.29 ms` | `< 50 ms` |
| Latency per key (p50) | `8.60 µs` | — |
| Latency per key (p99) | `85.41 µs` | `< 1 ms` |
| Latency per key (max) | `0.58 ms` | — |
| `phonetic.convert` avg | `0.50 µs` | — |
| Post-startup heap allocations | `0` (`0 bytes`) | `0` |
| Idle memory (`VmRSS` / `RssAnon`) | `7.43 MB` / `0.25 MB` | `<= 8 MB` |
| Peak memory (`VmHWM`) | `10.04 MB` | `<= 12 MB` |

## Licenses

- **Lekha code:** zlib ([LICENSE](LICENSE))
- **Bundled data** ([data/NOTICE](data/NOTICE)):
  - **okkhor** (Avro rules and golden tests): MIT
  - **upodesh** (word list and phonetic patterns): MIT
  - **riti** (suffixes, autocorrect, Probhat layout): MPL-2.0 (unmodified data files)

Run `lekha licenses` to inspect every license text bundled into the binary.
