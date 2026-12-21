# Handover: say "continue" to resume

Last updated 2026-12-22. Orchestrator: Claude (the /orchestrator skill). Workers: **opencode-go/deepseek-v4.1-flash only**. The user wants orchestrator tokens saved hard.

## Resume steps
1. Read `PLAN.md` (spec), `docs/tasks/README.md` (worker rules, waves, card index) and this file.
2. Start the next wave (below). Run up to **4 workers at once**, never a `-fast` model, never a model switch without asking.
3. For each finished worker: read only its report block, run its package checks yourself, spot-check the risky parts, then commit **one commit per card** (the user approved commits; never push). Commit onaz changes inside `vendor/onaz` on branch `lekha`, then bump the submodule.
4. Stop and ask the user at U1 (D5), U2 (D6) and U3 (G3). These are checks on the user's desktop.

## Worker mechanics (tested)
- Prompt: `python3 -I .agents/tools/mkprompt.py <run_dir> <ID> "<cards title>" "<card refs>" "<owned files>" "<watch-out lines joined by \n>" "<pkg dirs to check>"` writes `<run_dir>/<ID>-R1.md`. Keep run dirs outside the repo (OS temp).
- Run, from the repo root:
  `(opencode run -m opencode-go/deepseek-v4.1-flash --auto --session ses_lekha<ID> --title "lekha <ID>" "$(cat <run_dir>/<ID>-R1.md)" > <run_dir>/<ID>-R1.log 2>&1; echo "exit=$?" >> <run_dir>/<ID>-R1.log) &`
  Session IDs **must start with `ses`**. Fixes go to the same `--session`.
- Wait with a background `until grep -q '^exit=' <log>; do sleep 30; done`, then read `sed -n '/=== WORKER REPORT/,/=== END/p' <log>`.
- Workers must not run `just check` / `just test` while others are active; the prompt gives per-package `odin check/test` commands instead.
- Simple cards: the implementer writes its own tests. Separate test writers (also DeepSeek) only for C3b, C3d, C5a and C5b, if their reports look weak.
- Batch small related cards into one task to save review tokens (for example C6a+E1+G1 was one task).

## Done (committed, gate green: just check 14/14, just test 7/7)
A1 A2 B0 B1 B2 B3 B4 C1a C1b C4a C4b C6a D1 D2 E1 F1 (onaz `lekha` branch) G1

## Next waves (dependencies already met for wave 4)
| Wave | Cards |
|---|---|
| 4 | C2, C3a, C6b, D3, E2 |
| 5 | C3b, D4, E4 |
| 6 | C3c, D5 (**U1**), E3 |
| 7 | C3d, E5 |
| 8 | C5a |
| 9 | C5b |
| 10 | D6 (**U2**), F2 |
| 11 | F3, G2, G3 (**U3**) |
| 12 | G4 |

## Facts learned (do not re-research)
- **IBus 1.5.34 has no per-user component dir** (`ref/ibus/src/ibusregistry.c:274-281` is `#if 0`). The GNOME component XML must go in `/usr/share/ibus/component/` with sudo. D5 and E3 must use the system path. `IBUS_COMPONENT_PATH` replaces the default dir, so do not use it.
- IBus does not pass `IBUS_ADDRESS` to engines. Engines read the address file `~/.config/ibus/bus/…` (`docs/ibus-notes.md` §2).
- The F1 card's example opcodes were off by one (`destroy` = 0). The committed constants were recounted from the XML and are correct.
- The blob is 5.19 MB (159 427 words, 166 patterns, 737 suffixes, 5314 autocorrect entries, 203 Probhat keys).
- onaz dbus writer type: `dbus.Writer`.

## Open nits (fix when convenient)
- The `justfile` recipe `check-cross` does not depend on `dict` (`build/dict.bin` is needed to compile `src/engine/dict`).
