# E: Desktop setup (`lekha setup`, `lekha remove`, `lekha doctor`)

`src/desktop` is Linux-only, so every file carries `#+build linux`. The logic is split in two:
- **Plan** builds a list of actions without changing anything.
- **Apply** executes the list, or only prints it when `--dry-run` is given.

### E1: Environment detection
- Owns: `src/desktop/env.odin`, `src/desktop/env_test.odin`
- Reads: `PLAN.md` §2.6, `/usr/local/Odin/core/os/` (env and file reading)
- Depends: A2
- Size: about 250 LOC
- Contract:
  ```odin
  Family  :: enum u8 { Unknown, Debian, Fedora, Arch, Suse }
  Desktop :: enum u8 { Other, Gnome, Kde }
  Env :: struct { family: Family, distro_id: string, desktop: Desktop, wayland: bool, home: string, exe_path: string, is_root: bool }
  parse_os_release :: proc(text: string) -> (family: Family, id: string) // pure; uses ID first, then the words in ID_LIKE
  parse_desktop    :: proc(xdg_current_desktop: string) -> Desktop        // pure; ':'-separated, case-insensitive; contains GNOME → Gnome, KDE → Kde
  env_detect :: proc(allocator := context.allocator) -> (Env, bool)        // reads /etc/os-release, XDG_CURRENT_DESKTOP, XDG_SESSION_TYPE, HOME, /proc/self/exe, geteuid
  ```
- Family mapping:
  - `ubuntu`, `debian`, `linuxmint`, `pop` → Debian
  - `fedora`, `rhel`, `centos` → Fedora
  - `arch`, `manjaro`, `endeavouros` → Arch
  - `opensuse*`, `suse`, `sles` → Suse
- Acceptance:
  - Ubuntu os-release text gives Debian.
  - Fedora gives Fedora.
  - `ID=pop` with `ID_LIKE="ubuntu debian"` gives Debian.
  - An unknown ID gives Unknown.
  - `ubuntu:GNOME` gives Gnome. `KDE` gives Kde. `Hyprland` gives Other.
- Done: gate passes.

### E2: Action plan and executor
- Owns: `src/desktop/plan.odin`, `src/desktop/apply.odin`, `src/desktop/plan_test.odin`
- Reads: `/usr/local/Odin/core/os/` (process execution in the new `core:os`; check the real procs), `src/sys/atomic_linux.odin`, `vendor/onaz/lib/platform/linux/dbus/client_linux.odin`
- Depends: E1, C4b
- Size: about 350 LOC
- Contract:
  ```odin
  Write_File  :: struct { path: string, content: string, sudo: bool }
  Remove_File :: struct { path: string, sudo: bool }  // a missing file is not an error
  Run         :: struct { argv: []string }            // must exit 0
  Action :: union { Write_File, Remove_File, Run }
  Plan :: struct { actions: [dynamic]Action, notes: [dynamic]string } // notes = lines printed for the user
  plan_describe :: proc(a: Action, buf: []byte) -> string // one human line, e.g. "write /home/u/.local/share/ibus/component/lekha.xml"
  plan_apply :: proc(p: ^Plan, dry_run: bool) -> bool     // prints "→ <describe>" for each action; stops at the first failure and prints its error
  ```
- Rules:
  - A `Write_File` without sudo uses `write_atomic`.
  - A `Write_File` with sudo writes a temp file, then runs `sudo install -D -m 0644 <tmp> <path>`.
  - A `Remove_File` with sudo runs `sudo rm -f <path>`.
  - With `dry_run`, nothing runs; only the descriptions are printed.
- Acceptance: on a temp dir, a plan of Write, Write, Remove applies correctly. A dry run changes nothing. A `Run{"false"}` makes `plan_apply` return false and stops the actions after it.
- Done: gate passes.

### E3: GNOME setup and remove actions
- Owns: `src/desktop/gnome.odin`, `src/desktop/gnome_test.odin`
- Reads: `docs/ibus-notes.md` §7, `install/lekha.xml.in`, `docs/manual-install.md`, `src/config/config.odin`
- Depends: E2, D5
- Size: about 300 LOC
- Contract:
  ```odin
  parse_sources  :: proc(gvariant_text: string, out: [][2]string) -> (n: int, ok: bool) // parses "[('xkb', 'us'), ('ibus', 'lekha-avro')]"; "@a(ss) []" means empty
  format_sources :: proc(src: [][2]string, buf: []byte) -> string
  gnome_setup  :: proc(env: Env, cfg: config.Config, system: bool, p: ^Plan) -> bool
  gnome_remove :: proc(env: Env, system: bool, p: ^Plan) -> bool
  ```
- `gnome_setup` plans these steps:
  1. Write the component XML to the per-user path (notes §7), or to `/usr/share/ibus/component/lekha.xml` with sudo when `system` is set or no per-user path exists. Substitute `@EXEC@` with `env.exe_path`.
  2. `Run{"ibus", "restart"}`.
  3. Read the current input sources with `gsettings get org.gnome.desktop.input-sources sources`. This read happens while planning, including in a dry run. Add `('ibus','lekha-avro')` if `cfg.avro` is set and `('ibus','lekha-probhat')` if `cfg.probhat` is set. Remove disabled Lekha entries and keep everything else in order.
  4. `Run{"gsettings","set","org.gnome.desktop.input-sources","sources",<formatted>}`, but only if the list changed.
- `gnome_remove` plans the reverse: drop every `lekha-*` source, remove the XML, and restart IBus.
- Acceptance: `parse_sources` and `format_sources` round trip on 4 samples, including the empty list and quotes. The planning logic, tested with a fake current-sources string through a `@(private)` seam, adds and removes the right entries and does not duplicate them.
- Done: gate passes.

### E4: KDE setup and remove actions
- Owns: `src/desktop/kde.odin`, `src/desktop/kde_test.odin`, `install/lekha-kwin.desktop.in`
- Reads: E2
- Depends: E2
- Size: about 200 LOC
- `install/lekha-kwin.desktop.in`:
  ```
  [Desktop Entry]
  Type=Application
  Name=Lekha
  Comment=Bangla input method
  Exec=@EXEC@ kwin
  NoDisplay=true
  X-KDE-Wayland-VirtualKeyboard=true
  ```
- Contract:
  ```odin
  kde_setup  :: proc(env: Env, system: bool, p: ^Plan) -> bool
  kde_remove :: proc(env: Env, system: bool, p: ^Plan) -> bool
  ```
- `kde_setup` plans these steps:
  1. Write the desktop file to `~/.local/share/applications/lekha-kwin.desktop`, or to `/usr/share/applications/` with sudo.
  2. `Run{"kwriteconfig6","--file","kwinrc","--group","Wayland","--key","InputMethod",<desktop file path>}`.
  3. `Run{"dbus-send","--session","--type=method_call","--dest=org.kde.KWin","/KWin","org.kde.KWin.reconfigure"}`.
- `kde_remove` plans the reverse: `kwriteconfig6 ... --key InputMethod --delete`, remove the file, and reconfigure.
- Acceptance: the planned actions match the expected list for user mode and for system mode.
- Done: gate passes. Mark it untested on a real KDE desktop in NOTES.

### E5: `lekha doctor`, and wiring setup and remove into `cmd/lekha`
- Owns: `src/desktop/doctor.odin`, `src/desktop/run.odin`, `src/desktop/doctor_test.odin`; `cmd/lekha/main.odin` (the `setup`, `remove` and `doctor` cases only)
- Reads: E1–E4
- Depends: E3, E4
- Size: about 350 LOC
- Contract:
  ```odin
  Check :: struct { name: string, ok: bool, detail: string, fix: string } // fix = an exact shell command, or ""
  doctor_checks :: proc(env: Env, buf: []Check) -> int
  run_setup  :: proc(args: []string) -> int   // flags: --system, --dry-run
  run_remove :: proc(args: []string) -> int
  run_doctor :: proc(args: []string) -> int   // prints a ✓/✗ table; exits 1 if any check fails
  ```
- Checks:
  1. A Wayland session.
  2. The desktop is GNOME or KDE.
  3. On GNOME: `ibus-daemon` is running (scan `/proc/*/comm`), the component file exists, and a `lekha-*` source is enabled.
  4. On KDE: `kwin_wayland` is running, and kwinrc InputMethod points at the Lekha desktop file (read it with `kreadconfig6`).
  5. A Bangla font is present: `fc-list :lang=bn` gives a non-empty output.
  6. On KDE only: `libharfbuzz.so.0`, `libfreetype.so.6`, `libfontconfig.so.1` and `libxkbcommon.so.0` can be loaded with `core:dynlib`.
- Fix commands. **Use exactly these package names; do not invent others.**

  | Need | Debian | Fedora | Arch | Suse |
  |---|---|---|---|---|
  | IBus | `sudo apt install ibus` | `sudo dnf install ibus` | `sudo pacman -S ibus` | `sudo zypper install ibus` |
  | Bangla font | `sudo apt install fonts-noto-core` | `sudo dnf install google-noto-sans-bengali-fonts` | `sudo pacman -S noto-fonts` | `sudo zypper install google-noto-sans-bengali-fonts` |
  | HarfBuzz / FreeType / fontconfig / xkbcommon | `sudo apt install libharfbuzz0b libfreetype6 libfontconfig1 libxkbcommon0` | `sudo dnf install harfbuzz freetype fontconfig libxkbcommon` | `sudo pacman -S harfbuzz freetype2 fontconfig libxkbcommon` | `sudo zypper install libharfbuzz0 libfreetype6 libfontconfig1 libxkbcommon0` |

  An Unknown family prints the Debian line with the prefix "(adapt to your distro)".
- `run_setup` follows these steps:
  1. Detect the environment.
  2. Require Wayland and GNOME or KDE, otherwise print why and exit 1.
  3. Parse the config, defaulting if it is missing.
  4. Build the plan for the desktop and print a header.
  5. Call `plan_apply`.
  6. Print the notes, such as "Switch with Super+Space".
- `run_remove` mirrors it.
- **U (with D6):** `./lekha setup --dry-run` lists the changes. `./lekha setup` enables Lekha in GNOME's switcher. `./lekha doctor` is all ✓. `./lekha remove` leaves no trace (component file gone, source removed).
- Done: gate passes.
