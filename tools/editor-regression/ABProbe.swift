// Injected only into the disposable framechecks app.
import os
import BOKKICore

enum ABKernel {
    static let state = OSAllocatedUnfairLock(initialState: (blood: false, swift: 0, native: 0, failed: 0))
    static var enabled: Bool { state.withLock { $0.blood } }
    static func select(_ blood: Bool) { state.withLock { $0 = (blood,0,0,0) } }
}

@MainActor
final class ABReport: ObservableObject {
    static let shared = ABReport()
    @Published var status = "Loading 4K"
    @Published var finished = false
    var rows = [String]()
    var cancelled = false

    private var costs = [String: Double]()
    func record(_ label: String, _ start: Double) {
        let elapsed = (CACurrentMediaTime()-start)*1000
        let key = status + "." + label
        costs[key] = max(costs[key] ?? 0, elapsed)
    }

    func begin(_ blood: Bool) {
        costs.removeAll()
        ABKernel.select(blood)
        rows = [blood ? "Blood" : "Swift", "QA01H"]
        finished = false
        cancelled = false
        status = "Loading 4K"
    }

    func end(_ result: String) {
        let stats = ABKernel.state.withLock { $0 }
        rows.append(result)
        for key in costs.keys.sorted() { rows.append("\(key)=\(costs[key] ?? 0)") }
        rows.append("swift=\(stats.swift) native=\(stats.native) failed=\(stats.failed) T\(ProcessInfo.processInfo.thermalState.rawValue)")
        let valid = (stats.blood ? stats.native > 0 && stats.swift == 0 : stats.native == 0 && stats.swift > 0)
        if !valid || stats.failed > 0 || cancelled { rows.append("INVALID kernel or scene") }
        let url = URL.documentsDirectory.appendingPathComponent("AB-" + UUID().uuidString + ".txt")
        do {
            try rows.joined(separator:"\n").write(to: url, atomically:true, encoding:.utf8)
            status = (rows.contains { $0.contains("INVALID") } ? "INVALID " : "Done ") + String(url.lastPathComponent.prefix(11))
        } catch { status = "Report write failed" }
        finished = true
    }
}

struct ABGate<Content: View>: View {
    @ObservedObject private var qa = ABReport.shared
    @State private var started = false
    @State private var heat = ProcessInfo.processInfo.thermalState
    @Environment(\.scenePhase) private var phase
    @ViewBuilder var content: () -> Content
    var body: some View {
        Group {
            if started {
                content().overlay(alignment: .top) {
                    HStack {
                        Text("T\(heat.rawValue) " + (ABKernel.enabled ? "B " : "A ") + qa.status)
                        if qa.finished { Button("Back") { started = false }.buttonStyle(.borderedProminent).frame(minWidth: 70, minHeight: 44) }
                    }.padding(8).background(.black).foregroundStyle(.white).padding(.top,50)
                }
                .onAppear { DialFrameProbe.shared.warm() }
                .onDisappear { DialFrameProbe.shared.detach() }
            } else {
                VStack(spacing:24) {
                    Text("Editor QA 01H • Thermal \(heat.rawValue)")
                    Button("Refresh") { heat = ProcessInfo.processInfo.thermalState }
                    ForEach(0..<2) { i in
                        Button(i == 0 ? "A Swift 4K" : "B Blood 4K") {
                            heat = ProcessInfo.processInfo.thermalState
                            guard heat == .nominal else { return }
                            qa.begin(i == 1)
                            started = true
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            heat = ProcessInfo.processInfo.thermalState
            if heat.rawValue >= 2 && started { qa.cancelled = true }
        }
        .onChange(of: phase) { _, next in
            heat = ProcessInfo.processInfo.thermalState
            if started && next != .active { qa.cancelled = true }
        }
    }
}

extension EditorModel {
    func runAB() async {
        let qa = ABReport.shared
        let dial = DialFrameProbe.shared
        guard project.cuts.count == 6, project.clips.count == 6,
              project.clips.allSatisfy({ $0.pixelWidth == 3840 && $0.pixelHeight == 2160 &&
                  SampleVideos.url(for: $0.assetIdentifier) != nil }) else { qa.end("INVALID fixture"); return }
        func wait(_ ms: Int) async { try? await Task.sleep(for:.milliseconds(ms)) }
        await wait(2200)
        let pcm = (0..<240000).map { Int16(truncatingIfNeeded: $0 * 997) }
        let summary = await Task.detached {
            var times = [Double]()
            var signature = 0.0
            for _ in 0..<9 {
                let start = CACurrentMediaTime()
                var acc = EditorWavePeaks(width:80)
                for i in stride(from:0,to:pcm.count,by:1024) {
                    acc.append(pcm[i..<min(pcm.count,i+1024)])
                }
                let values = acc.finish()
                times.append((CACurrentMediaTime() - start)*1000)
                signature += values.reduce(0.0) { $0 + Double($1) }
            }
            return "PCM median=\(times.sorted()[4]) signature=\(signature)"
        }.value
        qa.rows.append(summary)
        for playNow in [false,true] {
            if qa.cancelled { qa.end("INVALID scene"); return }
            qa.status = playNow ? "Dial playing" : "Dial paused"
            dial.reset(false)
            if playNow { play() }
            await wait(1000)
            let meter = EditMeter()
            meter.start()
            for index in [1,2,3,4,0,4,3,2,1,0] {
                NotificationCenter.default.post(name: .init("QA01Turn"), object: index)
                await wait(105)
            }
            await wait(750)
            qa.rows.append(meter.finish(qa.status, []) + "\n" + dial.report)
            if !dial.report.contains("2345154321 #10") ||
               !dial.report.contains("play\(playNow ? 10 : 0) stop0 swap0") { qa.rows.append("INVALID dial") }
            pause()
            await wait(500)
        }
        guard !qa.cancelled, page == .cuts else { qa.end("INVALID cut mode"); return }
        await runCutProbe()
        qa.end(lastSaid)
    }
}
