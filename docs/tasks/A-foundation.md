# A: Foundation

### A1: Gate tool and justfile
- Owns: `tools/gate/main.odin`, `justfile`
- Reads: `vendor/onaz/tools/gate/main.odin`, `vendor/onaz/justfile`, `AGENTS.md`
- Depends: none
- Size: about 350 LOC (mostly copied)
- Goal: `just check` and `just test` run the onaz gate rules over Lekha's own packages only.
- Steps:
  1. Copy `vendor/onaz/tools/gate/main.odin` to `tools/gate/main.odin`.
  2. Remove the WASM mode (`check-wasm`, `run_wasm`, `WASM_PKGS`, the overlay code) and `SKIP_ENV` / `SKIP_PKG`.
  3. Discover packages under `cmd/`, `src/` and `tools/` only. Always skip `vendor/`, `ref/`, `build/`, `data/`, `docs/` and `.git/`.
  4. Pass both collections to every odin call: `-collection:onaz=vendor/onaz/lib -collection:lekha=src`. Keep the same `VET` flags. Tests add `-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true`.
  5. Programs (`package main`) are checked without `-no-entry-point`; libraries are checked with it. Keep the onaz behaviour.
  6. The `justfile` gets the recipes `check`, `test`, `check-cross` (windows_amd64 is not needed: `linux_arm64` only) and `build`. `build` runs `odin build cmd/lekha -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:lekha`. Add `release`, which is `build` plus `-o:speed -lto:thin -min-link-libs`.
- Done: `just check` and `just test` run and exit 0 on a tree with no packages yet. `tools/gate` itself passes `just check`.

### A2: Package skeleton and `lekha` dispatch
- Owns: `cmd/lekha/main.odin`; one `doc.odin` in each package folder below
- Reads: `PLAN.md` §2.6 and §3, `AGENTS.md`
- Depends: A1
- Size: about 150 LOC
- Goal: every package exists, so later cards only fill them in, and `lekha` dispatches subcommands.
- Steps:
  1. Create `doc.odin` with a `package <name>` line and a one-line comment in each of these folders. Package names are the last path part.
     - `src/engine/phonetic`, `src/engine/fixed`, `src/engine/dict`, `src/engine/search`, `src/engine/session`
     - `src/config`, `src/store`, `src/sys`, `src/backend/ibus`, `src/backend/kwin`, `src/desktop`
     - `src/sys`, `src/backend/*` and `src/desktop` are Linux-only, so give their `doc.odin` the tag `#+build linux`.
  2. `cmd/lekha/main.odin` is `package main`. It reads `os.args[1]` and uses a `switch` over the strings `setup`, `remove`, `doctor`, `licenses`, `version`, `ibus` and `kwin`.
     - `version` prints `lekha 0.1.0` and exits 0.
     - Every other subcommand prints `lekha <cmd>: not implemented yet` to stderr and exits 2.
     - No argument, or an unknown one, prints a usage list (one line per command, text from PLAN §2.6) and exits 1.
  3. Put the version in `LEKHA_VERSION :: "0.1.0"` in `cmd/lekha/main.odin`.
- Done: `just check` and `just test` pass. `just build && ./lekha version` prints `lekha 0.1.0`.
