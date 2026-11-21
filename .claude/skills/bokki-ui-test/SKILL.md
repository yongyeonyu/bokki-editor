---
name: bokki-ui-test
description: Run BOKKI Editor's simulator UI tests or engine tests and record the result. Use when asked to run, rerun or check a UI test, after editing a flow a UI test covers, or when a test fails with "the editor never appeared".
---

# Run BOKKI tests

Commands (also in `CLAUDE.md` "Building and testing"; SIM is this project's simulator only):

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor
SIM=0C68E331-E75D-4B85-9A25-0203AB96AB04
uptime                                   # load over ~50: expect launch timeouts, rerun those
xcodebuild build-for-testing -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=$SIM -derivedDataPath $X/dd
xcodebuild test-without-building -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=$SIM -derivedDataPath $X/dd \
  -only-testing:BOKKIUITests/<Class>[/<test>] [-test-iterations 5]
```

1. Is the drive mounted (`ls /Volumes/외장형HDD`)? If not, say so; do not build on the Mac disk (nearly full).
2. Videos in the simulator library: `xcrun simctl addmedia $SIM Tests/Fixtures/clips/*.mov` (five-video test needs a five-clip album).
3. Run long builds and the full suite in the background; wait for the notification, never poll.
4. Judge only by `** TEST SUCCEEDED **` / `** TEST BUILD SUCCEEDED **` and `Test Case … passed/failed`. The exit code lies.
5. "editor never appeared" = launch over 60 s = a run failure caused by Mac load: rerun, record it as such.
6. A test that failed once and then passed is not fixed: rerun with `-test-iterations 5` or more. Failure messages must
   carry `cutlist.label`; read `sel=`, `mode=`, `touches=` (`D` finger down, `B` touchBegan, `LP` long press) before guessing.
7. Record: a new top row in `docs/TESTING.md` "최근 결과" (what, simulator, load, result, date, count of runs). Tick or
   edit the matching `test.md` item. Do not touch other simulators or the iPad Pro.
8. Delete this run's logs and `.xcresult` files when done (not the `dd*` folders without the owner's word).
