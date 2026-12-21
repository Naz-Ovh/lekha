# G: Ship

### G1: `lekha licenses`
- Owns: `cmd/lekha/licenses.odin`; `cmd/lekha/main.odin` (the `licenses` case only)
- Reads: `LICENSE`, `data/NOTICE`, the `data/*/LICENSE*` files
- Depends: B0, A2
- Size: about 80 LOC
- Goal: print Lekha's zlib license, then `data/NOTICE`, then each bundled license, every one embedded with `#load`.
- Done: gate passes. `./lekha licenses` prints every license.

### G2: `tools/bench`
- Owns: `tools/bench/main.odin`, `tools/bench/corpus.odin`
- Reads: the C5 contracts, `src/engine/phonetic/testdata/avro_golden.tsv`, `data/riti/autocorrect.json` (its keys only)
- Depends: D6
- Size: about 300 LOC
- Goal: measure the PLAN §1 budgets and fail when any one is missed.
- Steps:
  1. Build the corpus: the inputs from `avro_golden.tsv` plus every autocorrect key that is all ASCII letters. Split them into words, which gives several thousand roman words.
  2. Measure start-up: the time for `blob_open(EMBEDDED)` + `picks_create` + `session_create`.
  3. For each word, feed each letter as a key press, then Right, then Space, timing every `session_key` with `time.tick_now`.
  4. Wrap the whole replay in a `mem.Tracking_Allocator` and count the allocations that happen after start-up.
  5. Read `VmRSS` from `/proc/self/status` at the end.
  6. Print the key count, p50, p99 and max per key, the allocation count, the start-up time and the RSS. Exit 1 if p99 is 1 ms or more, any allocation happened, start-up is 50 ms or more, or RSS is over 20 MB.
- Add a `justfile` recipe `bench` that builds with `-o:speed` and runs it.
- Done: gate passes. The report contains the printed numbers.

### G3: `tools/pack` (U3)
- Owns: `tools/pack/main.odin`, `pack.yml` (if the onaz YAML route is used); `justfile` (the `pack` recipe only)
- Reads: `vendor/onaz/lib/pack/README.md`, `vendor/onaz/lib/pack/linux/` (the public procs), `install/`
- Depends: D6, E5
- Size: about 200 LOC
- Package contents:
  - `/usr/bin/lekha` (the release build)
  - `/usr/share/ibus/component/lekha.xml`, with `@EXEC@` set to `/usr/bin/lekha`
  - `/usr/share/applications/lekha-kwin.desktop`, with `@EXEC@` set to `/usr/bin/lekha`
  - `/usr/share/licenses/lekha/` (LICENSE and NOTICE)
- Outputs, in `build/pkg/`: `.deb`, `.rpm`, the Arch `.pkg.tar.zst` and `install.sh`.
  - `install.sh` installs per user by default (`~/.local/bin/lekha`, then runs `lekha setup`). With `--system`, it installs into `/usr/bin` with sudo.
- The package version comes from `LEKHA_VERSION`. The dependencies are `ibus` (recommended, not required). The post-install message is "Run `lekha setup` to enable Lekha."
- **U3 (user):** `sudo apt install ./build/pkg/lekha_*.deb`, then `lekha setup`, then typing works. `lekha remove`, then `sudo apt remove lekha`, leaves the system clean.
- Done: gate passes. The packages build, and the sizes are listed.

### G4: README
- Owns: `README.md`
- Reads: `PLAN.md`, `docs/manual-install.md`, `lekha` usage output
- Depends: G3
- Size: about 150 lines
- Sections:
  - what Lekha is
  - install (package, `install.sh`, from source)
  - `lekha setup` / `remove` / `doctor`
  - typing (the Avro basics, the candidate keys)
  - `config.toml`
  - desktops (GNOME tested; KDE untested)
  - performance numbers (from G2)
  - licenses
- Follow the English-clarity rule in `AGENTS.md`.
- Done: the orchestrator reviews it.
