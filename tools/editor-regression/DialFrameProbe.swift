// Test-only helper injected into the isolated Frame QA app by prepare_dial.py.
// Do not add this file to the shipping target.
import AVFoundation
import SwiftUI
import UIKit

@MainActor
final class DialFrameProbe: NSObject, ObservableObject {
    static let shared = DialFrameProbe()
    @Published private(set) var legacy = false
    @Published private(set) var report = "Warming up"
    private var link: CADisplayLink?
    private var origin = 0.0, last = 0.0, cold = 0.0, setup = 0.0
    private var ticks = 0
    private var gaps: [Double] = []
    private var recent = Array(repeating: 0.0, count: 30)
    private var baseline = 0.0
    private var releases: [Double] = []
    private var firstWaits: [Double] = []
    private var trace = ""
    private var until = 0.0
    private var running = 0, stopped = 0, swaps = 0
    private var maxSwitch = 0.0
    private var playingTime = 0.0
    private weak var editor: EditorModel?
    private var startMediaTime = 0.0
    private var previous: Double?
    private var fastest = Double.infinity
    private var windows = 0
    private var crossingMax = 0.0, followingMax = 0.0

    // Create the link once on entry. Never publish or replace it during a turn.
    func warm() {
        guard link == nil else { return }
        ticks = 0
        last = 0
        origin = CACurrentMediaTime()
        let display = CADisplayLink(target: self, selector: #selector(tick))
        display.add(to: .main, forMode: .common)
        link = display
        setup = (CACurrentMediaTime() - origin) * 1000
        reset(legacy)
    }

    func detach() {
        link?.invalidate()
        link = nil
        until = 0
    }

    func reset(_ useLegacy: Bool) {
        legacy = useLegacy
        until = 0
        gaps.removeAll(keepingCapacity: true)
        releases.removeAll(keepingCapacity: true)
        firstWaits.removeAll(keepingCapacity: true)
        trace = ""
        running = 0
        stopped = 0
        swaps = 0
        maxSwitch = 0
        playingTime = 0
        previous = nil
        fastest = .infinity
        windows = 0
        crossingMax = 0
        followingMax = 0
        baseline = 0
        report = ticks >= 30 ? startup : "Warming up"
    }

    private var startup: String {
        String(format: "setup %.2f cold %.1f ms | ready", setup, cold)
    }

    func measure(_ model: EditorModel, action: () -> Void) {
        guard ticks >= 30 else {
            action()
            return
        }
        let now = CACurrentMediaTime()
        if until == 0 {
            if windows == 0 { baseline = recent.max() ?? 0 }
            editor = model
            windows += 1
            startMediaTime = model.player.currentTime().seconds
        }
        if let previous { fastest = min(fastest, (now - previous) * 1000) }
        previous = now
        let playing = model.isPlaying
        let item = model.player.currentItem
        if playing { running += 1 }
        releases.append(now)
        until = now + 0.65
        let start = CACurrentMediaTime()
        action()
        maxSwitch = max(maxSwitch, (CACurrentMediaTime() - start) * 1000)
        if playing && !model.isPlaying { stopped += 1 }
        if model.player.currentItem !== item { swaps += 1 }
        trace += String((EditorPage.allCases.firstIndex(of: model.page) ?? -1) + 1)
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        defer { last = now }
        ticks += 1
        if ticks == 1 { cold = (now - origin) * 1000 }
        recent[ticks % recent.count] = ticks == 1 ? 0 : (now - last) * 1000
        if ticks == 30 { report = startup }
        guard until > 0 else { return }
        // Include the interval straddling the release. Overlapping windows
        // share each tick exactly once, even for multiple turns in one frame.
        let gap = (now - last) * 1000
        gaps.append(gap)
        if firstWaits.count < releases.count {
            crossingMax = max(crossingMax, gap)
        } else {
            followingMax = max(followingMax, gap)
        }
        while firstWaits.count < releases.count {
            firstWaits.append((now - releases[firstWaits.count]) * 1000)
        }
        guard now >= until else { return }
        until = 0
        if let editor, startMediaTime.isFinite {
            let end = editor.player.currentTime().seconds
            if end.isFinite { playingTime += end - startMediaTime }
        }
        let sorted = gaps.sorted()
        let period = fastest.isFinite ? fastest : 0
        let first = firstWaits.max() ?? 0
        report = "\(trace.suffix(15)) #\(releases.count) w\(windows) " +
            String(format: "min%.0f f%.1f s%.1f", period, first, maxSwitch) +
            String(format: "\nn%d med%.1f max%.1f >34:%d pre%.1f", sorted.count,
                   sorted[sorted.count / 2], sorted.last ?? 0, sorted.filter(EditorSignalChecks.slow).count, baseline) +
            String(format: "\nplay%d stop%d swap%d dt%.2f", running, stopped, swaps, playingTime) +
            String(format: "\ncross%.1f after%.1f", crossingMax, followingMax) +
            "\nwaits_ms=" + firstWaits.map { String(format: "%.2f", $0) }.joined(separator: ",")
    }
}

struct DialProbeGate<Content: View>: View {
    @State private var started = false
    @State private var heat = ProcessInfo.processInfo.thermalState
    @Environment(\.scenePhase) private var phase
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if started {
                content().overlay(alignment: .top) {
                    DialProbeReadout(heat: heat.rawValue).padding(.top, 54)
                }
                .onAppear { DialFrameProbe.shared.warm() }
                .onDisappear { DialFrameProbe.shared.detach() }
            } else {
                VStack(spacing: 20) {
                    Text("Editor QA 01B")
                    Text("Thermal \(heat.rawValue)")
                    Button("Refresh") { heat = ProcessInfo.processInfo.thermalState }
                    Button("Start") {
                        heat = ProcessInfo.processInfo.thermalState
                        if heat == .nominal { started = true }
                    }.disabled(heat != .nominal).buttonStyle(.borderedProminent)
                }
            }
        }
        .onChange(of: phase) { _, next in
            if next == .active {
                heat = ProcessInfo.processInfo.thermalState
                if started { DialFrameProbe.shared.warm() }
            } else { DialFrameProbe.shared.detach() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            heat = ProcessInfo.processInfo.thermalState
        }
    }
}

private struct DialProbeReadout: View {
    let heat: Int
    @ObservedObject private var probe = DialFrameProbe.shared
    var body: some View {
        HStack(spacing: 3) {
            Button { probe.reset(!probe.legacy) } label: {
                Text(probe.legacy ? "A" : "B").frame(width: 42, height: 44).background(.blue)
            }
            Text("T\(heat) " + probe.report)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(4).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            Button { probe.reset(probe.legacy) } label: {
                Text("CLR").frame(width: 42, height: 44).background(.gray)
            }
        }
        .buttonStyle(.plain).foregroundStyle(.white).background(.black)
    }
}
