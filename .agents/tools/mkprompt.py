import sys
# usage: mkprompt.py R ID "cards" "cardfile(s)" "scope" "watch (\n sep)" "pkgs to check (space sep)" "check-only? extra lines"
R,ID,cards,cardfiles,scope,watch,pkgs=sys.argv[1:8]
V='-vet -vet-style -vet-semicolon -vet-tabs -vet-using-param -vet-nil-deref -vet-uninitialized -vet-atomic-access -disallow-do -warnings-as-errors'
C='-collection:onaz=vendor/onaz/lib -collection:lekha=src'
checks=[]
for p in pkgs.split():
    ne='' if p.startswith(('tools/','cmd/')) else ' -no-entry-point'
    checks.append(f'- `odin check {p} {C}{ne} {V}` exits 0')
    if not p.startswith(('tools/','cmd/')):
        checks.append(f'- `odin test {p} {C} {V} -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true` passes')
w='\n'.join('- '+x for x in watch.split('\\n') if x)
s=f'''# {ID}: Lekha {cards}

You are the engineer on this task in the Odin project at /mnt/Projects/project/personal/lekha (Odin dev-2026-12 nightly, onaz collection in vendor/onaz). Other workers edit other files in this tree at the same time.

## Read first
1. `AGENTS.md` (mandatory coding rules)
2. `docs/tasks/README.md`, section "Worker rules" (mandatory). Exception: write your own tests from each card's Acceptance list (no separate test writer).
3. {cardfiles}: your full spec (goal, owned files, contract, steps, done). Do them in the order listed.

## Scope
Only the files these cards own: {scope}. Nothing else. Existing code of finished cards is read-only for you.

## Watch out
{w}
- Do NOT run `just check` / `just test` (other workers are mid-edit). Use only the checks below. If `build/dict.bin` is missing, run `just dict` first.

## Check
{chr(10).join(checks)}

## Rules
No commits, no new dependencies, no other agents. Scratch files go to /tmp, never into the project.

## Report
Your last message is only this block, under 30 lines:
=== WORKER REPORT {ID} R1 ===
Status: done | partial | blocked
Summary:
Files:
Checks: (each command, pass/fail, last lines if failed)
Differences from the cards:
Problems:
Questions:
=== END REPORT ===
'''
open(f'{R}/{ID}-R1.md','w').write(s)
