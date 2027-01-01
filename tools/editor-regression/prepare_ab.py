"""Stage the on-screen A/B probe in a fresh, disposable Frame QA copy."""
from pathlib import Path
import filecmp
import shutil
import subprocess
import sys

here = Path(__file__).resolve().parent
target, media = (Path(arg).resolve() for arg in sys.argv[1:])
app = here.parents[1] / "App"
sources = target / "Sources"
if target == app.resolve() or sources.samefile(app / "Sources"):
    raise SystemExit("Isolated copy required")
if "PRODUCT_BUNDLE_IDENTIFIER = com.bokki.editor.framechecks;" not in (target/"BOKKI.xcodeproj/project.pbxproj").read_text():
    raise SystemExit("Wrong target")

def patch(name, changes, extra=""):
    path = sources / name
    if path.samefile(app / "Sources" / name):
        raise SystemExit("Shared file")
    data = path.read_text()
    for old, new in changes:
        if data.count(old) != 1:
            raise SystemExit(f"Unexpected anchor in {name}: {old}")
        data = data.replace(old, new)
    path.write_text(data + extra)

for i in range(1,7):
    name = f"sample-{i}.mp4"
    dimensions = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
        "stream=width,height,avg_frame_rate,duration", "-of", "csv=p=0", media/name], text=True).strip()
    if dimensions != "3840,2160,24/1,5.000000":
        raise SystemExit(f"Wrong fixture {name}: {dimensions}")
    dst = sources/"Resources/Samples"/name
    if dst.is_symlink() or (dst.exists() and dst.stat().st_nlink != 1) or not dst.resolve().is_relative_to(target):
        raise SystemExit("Use private QA resources")
    if not dst.exists() or not filecmp.cmp(media/name, dst, shallow=False):
        shutil.copyfile(media/name, dst)

subprocess.run([sys.executable,"-B",here/"prepare_dial.py",target],check=True)
meter = (here/"Performance.swift").read_text().split("@MainActor private func writeProbeReport")[0]
meter = meter.replace('            perform { $0.cuts = pieces }', '            ABReport.shared.status = "\\(count) setup"\n            perform { $0.cuts = pieces }')
meter = meter.replace("writeProbeReport(lastSaid)", "").replace('for phase in ["seek","edit","play"] {','''for phase in ["seek","edit","play"] {
                if ABReport.shared.cancelled { lastSaid = "INVALID interrupted"; return }
                ABReport.shared.status = "\\(count) \\(phase)"''')
# Measure explicit restoration separately from undo.
meter = meter.replace('["seek","edit","play"]', '["seek","edit","restore","play"]').replace(
    '} else { undo() }', '} else if phase == "restore" { perform { try $0.setDeleted(false,cutID:pieces[i].id) } } else { undo() }')
if 'phase == "restore"' not in meter or '"edit","restore"' not in meter:
    raise SystemExit("Missing restore phase")
# Compare optimized clocks and ruler boundaries outside the measured intervals.
meter = meter.replace('        let begin = CACurrentMediaTime()\n        play()', """        let expectedRuns = project.keptTimelineRanges().map { $0.start.seconds...$0.end.seconds }
        if rulerRanges != expectedRuns || editDuration != project.keptDuration ||
            editTime != project.keptTime(forTimeline: time) { rows.append("INVALID deleted clock") }
        let begin = CACurrentMediaTime()
        play()""")
if 'INVALID deleted clock' not in meter:
    raise SystemExit("Missing clock validation")
patch("BOKKIApp.swift",[("                DialProbeGate {","                ABGate {")],
      "\n"+meter+"\n"+(here/"ABProbe.swift").read_text())
patch("Screens/RootView.swift",[("let firstLaunch = !didRestore","let firstLaunch = false")])
patch("Screens/EditorView.swift",[
    ('            EditorPlayer(model: model)', r"""            EditorPlayer(model: model)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rect in
                    let report = ABReport.shared
                    report.rows.append("preview \(report.status) \(rect)")
                }"""),
    ('                lesson = 1\n','                Task { await model.runAB() }\n'),
    ('                    .overlay(alignment: .topLeading) { uiTestProbe }\n                    .animation(.easeInOut(duration: 0.2), value: model.toast)',
    '''                    .overlay(alignment: .topLeading) { uiTestProbe }
                    .task {
                        try? await Task.sleep(for:.milliseconds(650))
                        if !Task.isCancelled && !ABReport.shared.finished { trySamples() }
                    }
                    .animation(.easeInOut(duration: 0.2), value: model.toast)''')])
anchor = "        .onAppear { step = pages.firstIndex(of: model.page) ?? 0 }"
patch("Editor/EditorPages.swift",[(anchor,anchor+'''
        .onReceive(NotificationCenter.default.publisher(for: .init("QA01Turn"))) { event in
            if let i = event.object as? Int, pages.indices.contains(i) { choose(pages[i]) }
        }''')])
patch("Editor/EditorSignal.swift",[
    ("    private var scratch:", "    private let blood = ABKernel.enabled\n    private var scratch:"),
    ("        if n > 0 {","        if blood && n > 0 {"),
    ("                values.append(contentsOf:", "                ABKernel.state.withLock { $0.native += 1 }\n                values.append(contentsOf:"),
    ("        for value in samples {","        if n > 0 { ABKernel.state.withLock { if blood { $0.failed += 1 } else { $0.swift += 1 } } }\n        for value in samples {"),
    ("        let status = editorqa_gap_class", "        if !ABKernel.enabled { return !ms.isFinite || ms < 0 || ms > 34 }\n        let status = editorqa_gap_class")])

# Attribute synchronous work without publishing changes into SwiftUI mid-frame.
for anchor, label in [
    ("    func autosaveNow() {", "save"),
    ("    func rebuildItems() {", "rebuild"),
    ("    private func apply(_ newProject: EditProject, rebuild: Bool = true, haptic: Bool = true) {", "apply")
]:
    patch("Editor/EditorModel.swift", [(anchor, anchor + """
        let qaStart = CACurrentMediaTime()
        defer { ABReport.shared.record("%s", qaStart) }""" % label)])

patch("Editor/EditorModel.swift", [("                        batched = true", "                        batched = true\n                        ABReport.shared.rows.append(\"batch=\\(order.count)\")")])
