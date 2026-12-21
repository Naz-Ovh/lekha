# Lekha task cards

Each task is one **card**. A worker gets exactly one card ID and works only on that card.
Cards are grouped by stage: [A Foundation](A-foundation.md), [B Data](B-data.md), [C Engine](C-engine.md), [D GNOME](D-gnome.md), [E Desktop](E-desktop.md), [F KDE](F-kde.md) and [G Ship](G-ship.md).

## Worker models (decided by the user on 2026-12-22)

| Role | Model | Command |
|---|---|---|
| Implementer, every card | `opencode-go/deepseek-v4.1-flash` | `opencode run -m opencode-go/deepseek-v4.1-flash --auto --title "lekha <ID>" "<brief>"` |
| Acceptance-test writer | `opencode-go/glm-5.3-flash` | the same command, with `-m opencode-go/glm-5.3-flash` |
| Escalation after 2 failed rounds | Sonnet | **only after the user approves it for that card** |

Never use a `-fast` variant, never switch models on your own, and ask the user about any model error or fallback.

## Worker rules (read before every card)

1. **Read first.** Read `AGENTS.md`, then your card, then every file the card lists under *Reads*. Do not read other cards.
2. **Touch only owned paths.** Create or edit only the files listed under *Owns*. Do not edit any other file, even to "fix" it. If another file must change, stop and report it.
3. **Never edit frozen files.** These are any `*_accept_test.odin` file, anything under a `testdata/` folder, `ref/`, `data/`, `PLAN.md`, `AGENTS.md` and `docs/tasks/`. If a frozen test looks wrong, stop and report it. Do not change or skip it.
4. **Never touch `vendor/`** unless your card owns a path inside it.
5. **Match the contract exactly.** Use the names, types and signatures from the card character for character. Do not add public procs, types or fields that the card does not list. Private helpers (`@(private)`) are fine.
6. **No new dependencies.** Use only `core:`, `vendor:` and `onaz:` packages. Check every `core:` signature in `/usr/local/Odin/core/` before using it, and every onaz signature in `vendor/onaz/lib/`. Never guess.
7. **Keep sizes small.** Files are at most 550 lines and procs at most 100 lines. Each card states its expected size; going over 1.5× that means you are off track, so stop and report.
8. **Gate before reporting.** Run `just check` and `just test`. Both must pass with no errors and no warnings. Never claim a command passed without running it, and paste the last lines of its output.
9. **Stop after two failed attempts.** If the same error survives two honest fixes, stop and report it with the full error. Do not work around it with tricks, disabled checks, `#no_bounds_check`, `transmute` or by deleting code.
10. **No git commits.** Leave all changes uncommitted.

## Report format (the worker's final message)

```
CARD: <id>
STATUS: done | blocked
FILES: <every file created or changed>
GATE: <last 5 lines of `just check`> / <last 5 lines of `just test`>
NOTES: <anything the reviewer must know; open questions; deviations (should be none)>
```

## How a card runs

1. **Test writer.** If the card has an *Acceptance* section, a test-writer worker first writes `<pkg>/<name>_accept_test.odin` from that section alone, and the orchestrator reviews it. From then on the file is frozen.
2. **Implementer.** A second worker implements the card until the frozen tests and its own tests pass.
3. **Review.** The orchestrator reviews the diff against the card and re-runs `just check` and `just test`.
4. **User checks.** Cards marked **U** end with the user checking on their desktop.

A card marked **O** is done by the orchestrator, not a worker. These are data imports and the extraction of golden test data, kept away from workers so test data cannot be invented.

## Card template

```
### <ID>: <title>
- Owns: <exact paths>
- Reads: <exact paths>
- Depends: <card IDs>
- Size: <expected LOC>
- Goal: <one sentence>
- Contract: <exact types and signatures>
- Steps: <numbered>
- Acceptance: <test cases: input → expected>
- Done: <gate + extra checks>
```

## Waves (cards in the same wave can run in parallel)

| Wave | Cards |
|---|---|
| 1 | A1, then A2; B0 and B1 (O) |
| 2 | B2, B3, C1a, C4a, C6a, D1, E1, F1, G1 |
| 3 | B4, C1b, C4b, D2 |
| 4 | C2, C3a, C6b, D3, E2 |
| 5 | C3b, D4, E4 |
| 6 | C3c, D5 (**U1**), E3 |
| 7 | C3d, E5 |
| 8 | C5a |
| 9 | C5b |
| 10 | D6 (**U2**), F2 |
| 11 | F3, G2, G3 (**U3**) |
| 12 | G4 |

## Card index

| ID | Title | Depends |
|---|---|---|
| A1 | Gate tool and justfile | none |
| A2 | Package skeleton and `lekha` dispatch | A1 |
| B0 | **O** Reference sources, `data/` and NOTICE | none |
| B1 | **O** Golden test data | B0 |
| B2 | String-map section format: writer and reader | A2 |
| B3 | Trie section format: writer and reader | A2 |
| B4 | Blob container and `tools/dictc` | B2, B3, B0 |
| C1a | Avro rule table port | A2, B0 |
| C1b | Avro converter | C1a, B1 |
| C2 | Probhat converter | B4 |
| C3a | Input normalisation and pattern segmentation | B4 |
| C3b | Dictionary walk | C3a, B1 |
| C3c | Suffix join | C3b |
| C3d | Candidate list assembly | C1b, C3c, C4a |
| C4a | Picks store (core) | A2 |
| C4b | Picks file, crash-safe (Linux) | C4a |
| C5a | Session: typing, Backspace, Escape | C3d, C2 |
| C5b | Session: navigation and commit keys | C5a |
| C6a | Config parse and validate | A2 |
| C6b | Config file watcher (inotify) | C6a |
| D1 | IBus research notes | A2 |
| D2 | IBus value encoders | D1 |
| D3 | IBus bus address and connect | D1, C4b |
| D4 | IBus Factory and Engine service (fake candidates) | D2, D3 |
| D5 | Component XML and manual install (**U1**) | D4 |
| D6 | Connect session, config and picks to IBus (**U2**) | D5, C5b, C6b, C4b |
| E1 | Environment detection | A2 |
| E2 | Action plan and executor | E1, C4b |
| E3 | GNOME setup and remove actions | E2, D5 |
| E4 | KDE setup and remove actions | E2 |
| E5 | `lekha doctor` | E3, E4 |
| F1 | onaz protocol files: input-method-v1 and input-panel | A2 |
| F2 | KWin backend: keys, preedit, commit | F1, C5b, C6b |
| F3 | KWin candidate panel | F2 |
| G1 | `lekha licenses` | B0, A2 |
| G2 | `tools/bench` | D6 |
| G3 | `tools/pack` (**U3**) | D6, E5 |
| G4 | README | G3 |
