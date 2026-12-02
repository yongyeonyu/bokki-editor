# BOKKI Editor

A beginner's cut editor for iPhone: join the videos you shot, cut out what you don't want, add a transition, a line of
text, music, sound effects, a filter or a timelapse, and export one file to watch on a TV. Cuts are copied without re-encoding wherever possible, and every
export is checked against its sources frame by frame before it reaches the photo library. Paid app, $0.99.

## Where things are

| Path | What |
|---|---|
| `App/` | The iOS app (SwiftUI). `App/README.md` covers structure, launch arguments and the TestFlight script. |
| `Sources/BOKKICore/` | The engine: planning, lossless copy, re-encoding, dissolves, overlays, sound mix, verification. |
| `Sources/BOKKIVerifyKit/`, `Sources/bokki-verify/`, `Sources/bokki-cli/` | Verification scenarios and the command-line tools that run them. |
| `Tests/BOKKICoreTests/` | Engine, model and timeline tests. `Tests/Fixtures/clips/` holds the test clips. |
| `tools/` | TestFlight upload, App Store Connect helper, store screenshot and creative tools. |
| `Vendor/` | FFmpeg decode bridge and the LGPL compliance scripts. |

## Documents

| Document | Read it for |
|---|---|
| `CLAUDE.md` | Working rules: what needs the owner's word, where each fact is written, disk and device rules, build and test commands. |
| `docs/STATUS.md` | **Current state**: what the product is, the builds, decisions in force. Start here. |
| `test.md` | **What is left**: the owner's steps, development work, and every device check, as one checklist (Korean). |
| `docs/TESTING.md` | Test commands, results by date, device commands (Korean). |
| `docs/ENGINE.md` | How the engine works and why, with dated sections for each change. |
| `docs/UX-MODEL.md` | The beginner UI/UX model the screens follow (Korean). |
| `docs/NLE-DESIGN.md` | The multi-track timeline design (done through build 72). |
| `App/README.md` | The app's structure, launch arguments, behaviour rules, the TestFlight script (Korean). |
| `docs/store/` | Listing text (EN/KO), review notes, privacy policy, release checklist. |
| `docs/design/` | Design system, accessibility audit, design notes. |
| `docs/site/` | Copies of the website pages (the real site is a separate repository). |
| `docs/archive/` | Superseded plans and notes kept for reference. |
| `design/linear-dashboard/` | A stand-alone reference page and its spec; not part of the app. |

The engine depends on `../finalier-kit` and `../bokki-encoder-kit`; both must be checked out next to this repository.
