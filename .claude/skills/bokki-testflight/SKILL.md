---
name: bokki-testflight
description: Upload a BOKKI Editor build to TestFlight. Use only when the owner says "빌드업" or "테스트플라이트 올려"; never on your own.
---

# TestFlight build

Owner's word first. Batch all pending changes into one build; no per-fix uploads. Do nothing by hand that
`tools/testflight.sh` does.

1. `git status` and `git log --oneline -5`. Commit state matters: the script builds the committed HEAD and names dirty
   files in its report. Uncommitted work other sessions left is theirs: `--allow-dirty` only if the owner says so.
2. Pre-flight: `tools/testflight.sh --check`. Engine suite and app compile green since the last code change? (owner's rule:
   build when those pass; UI failures that are only Mac load are reported, not blocking.) Say what was not run.
3. Run `tools/testflight.sh` in the background (it takes a long time under load), wait for the notification. It bumps
   `App/generate_xcodeproj.py`, archives, exports, uploads, waits for `VALID`, and commits the bump (not pushed).
4. Verify in the run log: `** ARCHIVE SUCCEEDED **`, `** EXPORT SUCCEEDED **`, `UPLOAD SUCCEEDED`, processingState VALID.
   The exit code is not proof. `altool` plist warnings with a success line are fine.
5. Docs (skill `bokki-docs-sync`): STATUS builds row (build, source commit, what is in it, delivery id, "not attached,
   no LGPL pair, not seen on a device" as true), `test.md` items now checkable on this build, NEXT-PROMPT.
6. Report in Korean: build number, VALID, commit made by the script, nothing pushed, and the not-verified list.
7. Ask (do not do): attach to version 1.0 (`tools/asc.py attach`, ASC change), LGPL pair (skill `bokki-lgpl-pair`),
   commit of the doc edits, push.

Never touch credentials (`~/.appstoreconnect/`). Never put the owner's email or name into any outside request.
