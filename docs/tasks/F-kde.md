# F: KDE (KWin, input-method-v1)

This stage is **written and statically checked only**; nobody tests it on KDE in this session. Keep it fully isolated: `src/backend/kwin` must never import `src/backend/ibus`, and the reverse is also forbidden.

### F1: onaz protocol files: input-method-v1 and input-panel
- Owns: `vendor/onaz/lib/platform/linux/wayland/input_method_v1.odin`, `vendor/onaz/lib/platform/linux/wayland/input_method_v1_test.odin` — **on the onaz branch `lekha` only**
- Reads: `vendor/onaz/AGENTS.md`, `vendor/onaz/lib/platform/linux/wayland/text_input.odin` (copy its style exactly), `vendor/onaz/lib/platform/linux/wayland/README.md`, `ref/wayland-protocols/unstable/input-method/input-method-unstable-v1.xml`
- Depends: A2
- Size: about 150 LOC
- Goal: interface names and opcode constants for `zwp_input_method_context_v1`, `zwp_input_method_v1`, `zwp_input_panel_v1` and `zwp_input_panel_surface_v1`.
- Steps:
  1. Check `git -C vendor/onaz branch --show-current`. If it is not `lekha`, **stop**.
  2. For each interface, write its name constant and one constant per request and per event. Requests and events are numbered separately, from 0, in the order they appear in the XML. Copy the naming pattern from `text_input.odin`.
  3. Also add the enum values used later: `zwp_input_panel_surface_v1.position` (`center_bottom = 0`).
- Acceptance: the test asserts a handful of opcodes against the XML. For example, context `commit_string = 0`, `preedit_string = 1`, `keysym = 6`, `grab_keyboard = 7`, `key = 8`, `modifiers = 9`. The test writer must recount these from the XML and must not trust this card's numbers.
- Done: `odin check vendor/onaz/lib/platform/linux/wayland -collection:onaz=vendor/onaz/lib -no-entry-point` with the vet flags from `vendor/onaz/AGENTS.md` passes. `just check` passes.

### F2: KWin backend: keys, preedit and commit
- Owns: `src/backend/kwin/run.odin`, `src/backend/kwin/context.odin`, `src/backend/kwin/keyboard.odin`, `src/backend/kwin/loop_linux.odin`; `cmd/lekha/main.odin` (the `kwin` case only)
- Reads: F1, the protocol XML, `vendor/onaz/lib/platform/linux/wayland/` (`connection_linux.odin`, `display_linux.odin`, `wire.odin`), `vendor/onaz/lib/platform/linux/xkb/README.md`, the C5 contracts, `src/backend/ibus/run.odin` (as a pattern only; **do not import it**)
- Depends: F1, C5b, C6b
- Size: about 500 LOC
- Behaviour:
  1. Connect to Wayland, bind `zwp_input_method_v1` from the registry, and handle `activate(context)` and `deactivate(context)`.
  2. On `activate`, call `grab_keyboard` on the context and load the keymap from the `keymap` event fd with onaz xkb. Then feed `key` and `modifiers` events to xkb to get the keysym and mods, and build a `session.Key`.
  3. Drive the session, loading the blob, picks and config as D6 does, with layout Avro.
  4. Map `Output` to protocol requests:
     - commit gives `commit_string(serial, text)`
     - preedit gives `preedit_string(serial, text, commit=text)`
     - `pass_key` or not handled gives `keysym(serial, time, sym, state, modifiers)`, forwarding the key
  5. `serial` is the last value from the `commit_state` event.
  6. Run an epoll loop over the Wayland fd, the inotify watcher and the picks timerfd, as D6 does.
  7. Keep the candidate list in memory for F3, and do not draw it yet.
- Done: gate passes. NOTES lists every protocol request used, with its XML line, for the review.

### F3: KWin candidate panel
- Owns: `src/backend/kwin/panel.odin`, `src/backend/kwin/shm.odin`, `src/backend/kwin/panel_test.odin`
- Reads: `vendor/onaz/lib/gfx/text/README.md`, `vendor/onaz/lib/gfx/canvas/README.md`, `vendor/onaz/lib/platform/pools_linux.odin` (pattern only), the protocol XML (`zwp_input_panel_surface_v1`), F2
- Depends: F2
- Size: about 450 LOC
- Behaviour:
  1. Create a `wl_surface`, call `get_input_panel_surface`, then `set_overlay_panel`.
  2. Render into a double-buffered `wl_shm` buffer.
  3. Layout:
     - Horizontal by default, or vertical from config.
     - Each item is `<label> <word>`, with labels `0`–`9`.
     - The selected item gets a filled highlight.
     - Padding is 8 px and the font is 16 px, from fontconfig `sans:lang=bn` through onaz gfx/text.
  4. The panel hides (attach a null buffer and commit) when `cands` is nil.
  5. Never redraw when nothing changed.
- Acceptance (pure layout, in `panel_test.odin`): `panel_layout(words, selected, vertical)` returns item rectangles. The horizontal widths are monotonic, the vertical heights are equal, and the selected index is marked. Split `panel_layout` from the drawing code so it can be tested without Wayland.
- Done: gate passes. Mark it untested on a desktop in NOTES.
