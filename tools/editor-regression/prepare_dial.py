"""Add a warm display-link probe to a pristine, disposable framechecks app copy."""
from pathlib import Path
import sys

here = Path(__file__).resolve().parent
source = here.parents[1] / "App"
target = Path(sys.argv[1]).resolve()
paths = ("Sources/BOKKIApp.swift", "Sources/Editor/EditorPages.swift")
if source.resolve() == target or any((target / name).samefile(source / name) for name in paths):
    raise SystemExit("Use a separate copy of App")
if "PRODUCT_BUNDLE_IDENTIFIER = com.bokki.editor.framechecks;" not in (
    target / "BOKKI.xcodeproj/project.pbxproj"
).read_text():
    raise SystemExit("Requires the isolated framechecks bundle ID")

entry, pages = (target / name for name in paths)
app, dial = entry.read_text(), pages.read_text()
root = "                RootView(library: library, store: store)"
switch = "        model.switchPage(to: page, preservingPlayback: true)"
if app.count(root) != 1 or dial.count(switch) != 1 or "DialProbeGate" in app:
    raise SystemExit("Unexpected input. Prepare a fresh copy of the app.")
start = app.index(root)
end = app.index("\n            }", start)
app = (app[:start] + "                DialProbeGate {\n" + app[start:end] +
       "\n                }" + app[end:] + "\n" + (here / "DialFrameProbe.swift").read_text())
# Only the old pause/replace/seek behavior differs. Retain the production
# gesture surface, mode selection, player and toolbar in both conditions.
dial = dial.replace(switch, """        let probe = DialFrameProbe.shared
        probe.measure(model) {
            model.switchPage(to: page, preservingPlayback: !probe.legacy)
        }""")
entry.write_text(app)
pages.write_text(dial)
