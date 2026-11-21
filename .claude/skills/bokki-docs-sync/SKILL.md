---
name: bokki-docs-sync
description: Update BOKKI Editor's development docs at the end of a round or after a change lands - test.md, STATUS, TESTING, NEXT-PROMPT. Use when asked to update the docs, after a build, or when finishing work.
---

# Keep the docs true

One fact lives in one place (`CLAUDE.md` table). Point to it; never copy it.

1. **test.md**: tick `[x]` with date, device, build for what was seen; add new open work or checks; **delete finished
   groups** (history stays in git and `docs/TESTING.md`). A simulator check is not a device check: leave the device item
   open. Merge duplicates. Header line: latest build and the build attached to 1.0.
2. **docs/STATUS.md**: builds table row, decisions in force. Keep it short: a finished round's narrative goes to
   `docs/archive/` (move, do not delete). Cite function and file names, not line numbers.
3. **docs/TESTING.md**: a row at the top of "최근 결과" only if tests ran (what, simulator/device, Mac load, result,
   date). Old rows go to `docs/archive/TESTING-history-*.md`.
4. Other homes: engine facts `docs/ENGINE.md` (dated section), app structure and launch arguments `App/README.md`,
   store `docs/store/release-checklist.md`.
5. **docs/NEXT-PROMPT.md**: rewrite the prompt block: date, build baseline, "지금 할 일" taken from `test.md` (only what
   needs no owner approval, in order), the list of things to ask the owner first. It must stand alone in a fresh session.
6. Check: `grep -rn 'test.md §\|NEXT-PROMPT' --include='*.md' .` still points to real sections; builds table matches
   `git log` and `tools/asc.py` build list; nothing claims "seen on a device" that was not.
7. Report in Korean, with a separate list of what was not verified. Commit only when the owner asks; stage named paths.
