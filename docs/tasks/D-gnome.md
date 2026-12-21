# D: GNOME (IBus)

The user's machine runs **IBus 1.5.34** on Ubuntu 26.10 with GNOME on Wayland, with `ibus-daemon --panel disable` (GNOME Shell draws the popup). `ref/ibus` is pinned to tag `1.5.34`.

### D1: IBus research notes
- Owns: `docs/ibus-notes.md`
- Reads: `ref/ibus/src/` — `ibusshare.c`, `ibusbus.c`, `ibusengine.c`, `ibusfactory.c`, `ibusserializable.c`, `ibustext.c`, `ibusattrlist.c`, `ibusattribute.c`, `ibuslookuptable.c`, `ibustypes.h`, `ibuscomponent.c`, `ibusregistry.c`; `ref/ibus/bus/` as needed
- Depends: A2
- Size: about 250 lines of Markdown
- Goal: facts that D2–D6 and E3 can rely on.
- **Rule: every claim quotes the source.** Give the file and line range plus a short code excerpt. A claim without a quote is deleted at review. Write "NOT FOUND" rather than guessing.
- Sections (answer each one):
  1. **Launch:** how ibus-daemon starts an engine process from the component XML (`<exec>`), which arguments it passes, and which environment variables it sets (for example `IBUS_ADDRESS`).
  2. **Bus address:** the exact algorithm of `ibus_get_address()` / `ibus_get_socket_path()`, including the address file path format and how the display part is chosen on Wayland.
  3. **Registration:** what an engine process must do after connecting. Does it `RequestName` the component's `<name>`? What object paths and interfaces are expected?
  4. **Factory:** the interface name, the `CreateEngine` signature and return value, and how the engine object path is chosen.
  5. **Engine interface:** the full introspection XML of `org.freedesktop.IBus.Engine`: every method with its in/out signature and every signal with its signature. Copy the XML block verbatim.
  6. **Serializable wire format:** the exact D-Bus signature and field order of `IBusText`, `IBusAttrList`, `IBusAttribute` and `IBusLookupTable` (including `page_size`, `cursor_pos`, `cursor_visible`, `round`, `orientation`, `candidates`, `labels`), and how each is wrapped in a variant.
  7. **Component XML:** the full schema used by `ibuscomponent.c` (component and engine elements, the required fields), and the directories `ibusregistry.c` scans, including whether a per-user directory or an environment variable such as `IBUS_COMPONENT_PATH` exists.
  8. **ProcessKeyEvent:** the arguments `(keyval, keycode, state)`; the bit values of state for Shift, Control, Mod1 (Alt), Mod4, Mod5, Super and Release; and the meaning of the boolean reply.
  9. **Preedit:** the `UpdatePreeditText` arguments and the values of the `PREEDIT_CLEAR` / `PREEDIT_COMMIT` modes.
  10. **Orientation values** (`IBUS_ORIENTATION_*`), and how custom labels (`0`…`9`) are passed.
- Done: the orchestrator reviews every quote against `ref/ibus`. No gate is needed (Markdown only).

### D2: IBus value encoders
- Owns: `src/backend/ibus/serial.odin`, `src/backend/ibus/serial_test.odin`
- Reads: `docs/ibus-notes.md` §6 and §10, `vendor/onaz/lib/platform/linux/dbus/README.md`, `vendor/onaz/lib/platform/linux/dbus/wire.odin`, `wire_types.odin`, `wire_value.odin`
- Depends: D1
- Size: about 250 LOC
- Goal: write IBusText and IBusLookupTable into an onaz D-Bus message body, exactly as notes §6 describes.
- Contract (find the real onaz body-writer type name in `wire.odin`, use it as `W` below, and name it in NOTES):
  ```odin
  put_text   :: proc(w: ^W, text: string)                    // the variant-wrapped IBusText with an empty IBusAttrList
  put_lookup_table :: proc(w: ^W, cands: []string, cursor: int, page_size: int, vertical: bool) // labels "0".."9"; cursor_visible = true; round = true
  ```
- Steps: build the exact D-Bus signature strings from notes §6 as constants (`TEXT_SIG`, `ATTRLIST_SIG`, `TABLE_SIG`). Write the values in field order.
- Acceptance: encode, then decode with onaz's reader. The variant signature equals the constant from the notes, the decoded text equals the input, and the table holds the candidates in order with labels `0..n-1` and the given cursor.
- Done: gate passes.

### D3: IBus bus address and connect
- Owns: `src/backend/ibus/address.odin`, `src/backend/ibus/address_test.odin`
- Reads: `docs/ibus-notes.md` §1–§2, `vendor/onaz/lib/platform/linux/dbus/client_linux.odin` (`connect_to`), `src/sys/paths_linux.odin`
- Depends: D1, C4b
- Size: about 200 LOC
- Contract:
  ```odin
  address_from_file :: proc(text: string) -> (addr: string, ok: bool)   // parses the address file content; pure
  bus_address :: proc(allocator := context.allocator) -> (addr: string, ok: bool) // the algorithm from notes §2
  bus_connect :: proc() -> (c: dbus.Connection, ok: bool)  // use the real onaz type name
  ```
- Acceptance: `address_from_file` on a sample file in the notes' format returns the `IBUS_ADDRESS` value. Comment lines and a missing key give `ok=false`.
- Done: gate passes. The worker also runs a small manual check, `odin run` of a scratch file **outside the repo** that prints `bus_address()`, and pastes the output.

### D4: IBus Factory and Engine service (fake candidates)
- Owns: `src/backend/ibus/service.odin`, `src/backend/ibus/engine.odin`, `src/backend/ibus/run.odin`; `cmd/lekha/main.odin` (the `ibus` case only)
- Reads: `docs/ibus-notes.md` §3–§5, §8 and §9, D2, D3, `vendor/onaz/lib/platform/linux/dbus/server_linux.odin` and its README
- Depends: D2, D3
- Size: about 450 LOC
- Goal: a working IBus engine that is not wired to the real engine yet.
- Contract: `run :: proc() -> int` (the exit code). `cmd/lekha` calls `ibus.run()` for `lekha ibus`.
- Behaviour (spike):
  1. Connect (D3), register the component name, and export the Factory as described in the notes.
  2. `CreateEngine(name)` exports a new Engine object and returns its path.
  3. `ProcessKeyEvent` with a release event returns false.
  4. An ASCII letter shows preedit `লেখা` and the lookup table `["লেখা","লেখক","লেখো"]` with cursor 0, and returns true.
  5. Left/Up and Right/Down move the cursor with wrap-around, update the preedit to the selected word, and return true.
  6. Space commits the selected word, hides the table, clears the preedit, and returns false so the space passes through.
  7. Escape clears and returns true.
  8. Any other key returns false.
  9. Every other Engine method from notes §5 replies successfully and does nothing.
  10. Log one line per D-Bus method call to stderr. Block on the bus fd; never poll or sleep.
- Done: gate passes. `just build` succeeds. The worker cannot test it on the desktop, which happens in D5.

### D5: Component XML and manual install (U1)
- Owns: `install/lekha.xml.in`, `docs/manual-install.md`
- Reads: `docs/ibus-notes.md` §7, `PLAN.md` §2.1
- Depends: D4
- Size: about 120 lines
- Steps:
  1. `install/lekha.xml.in` follows notes §7. Use component name `org.freedesktop.IBus.Lekha` and exec `@EXEC@ ibus`. It has two engines:
     - `lekha-avro`: longname `Bangla (Lekha Avro)`, language `bn`, layout `us`
     - `lekha-probhat`: longname `Bangla (Lekha Probhat)`
  2. `docs/manual-install.md` gives copy-paste steps for the per-user path (if notes §7 found one) and the system path:
     - put the XML in place, replacing `@EXEC@` with the absolute path of `./lekha`
     - run `ibus restart`
     - add the source in GNOME Settings
     - read the logs
- **U1 (user):** follow `docs/manual-install.md`. In gedit and Firefox, the GNOME popup shows 3 items, the arrows change the underlined word, Space commits it, and Escape cancels.

### D6: Connect session, config and picks to IBus (U2)
- Owns: `src/backend/ibus/engine.odin`, `src/backend/ibus/run.odin`, `src/backend/ibus/loop_linux.odin`
- Reads: D4, C5a/C5b contracts, C6a, C6b, C4a/C4b, `docs/ibus-notes.md` §8
- Depends: D5, C5b, C6b, C4b
- Size: about 400 LOC
- Steps:
  1. Load the blob with `dict.blob_open(dict.EMBEDDED)` once at start-up.
  2. Load the picks from `data_dir()/picks.bin`; a missing or corrupt file means empty picks, logged.
  3. Read and parse `config_dir()/config.toml`; a missing file means `DEFAULT`. Log the warnings.
  4. Create one `Session` per Engine object, with `layout` taken from the engine name (`lekha-avro` gives `.Avro`, `lekha-probhat` gives `.Probhat`).
  5. Map IBus `(keyval, state)` to `session.Key` using the bits from notes §8. The release bit means `pressed=false`.
  6. Map `Output` to signals, in this order:
     - if `commit` is not empty: `CommitText`
     - then `UpdatePreeditText` (with `preedit`), or a cleared preedit if it is empty
     - then `UpdateLookupTable` if `cands` is not nil, otherwise `HideLookupTable`
     - reply `handled && !pass_key`
  7. `FocusOut` calls `session_focus_out` and emits its output. `Reset` calls `session_reset`.
  8. The event loop uses epoll over three fds:
     - the bus fd
     - the inotify watcher (reload the config, then call `session_set_options` on every session)
     - a timerfd that every 5 s writes the picks if `picks_dirty`
     - On SIGTERM, or when the bus closes, write the picks and exit 0.
- **U2 (user):** real Avro typing in gedit, Firefox, GNOME Text Editor and GNOME Terminal:
  - `ami` shows আমি with the popup.
  - The arrows switch the underlined word.
  - Space commits it.
  - `nodir` lists নদীর.
  - A pick is remembered after `ibus restart`.
  - Editing `config.toml` (for example `max_candidates = 5`) takes effect without a restart.
