import BOKKICore
import SwiftUI

// MARK: - Filter (colour look) panel

/// Picks a colour look for the selected cut: a row of the looks drawn on the cut's own picture, how strong it is, and
/// whether every cut gets it. The picture at the top shows the choice before it is applied.
struct LookPanel: View {
    let current: CutLook?
    /// A small still of the cut (nil while it loads, or when it cannot be read).
    let still: () async -> CGImage?
    let apply: (_ look: CutLook?, _ allCuts: Bool) -> Void
    private var dismiss = BKDismiss()

    @State private var chosen: String?
    @State private var strength: Double
    @State private var allCuts = false
    @State private var picture: CGImage?
    @State private var thumbnails: [String: CGImage] = [:]
    @State private var preview: CGImage?

    init(current: CutLook?, still: @escaping () async -> CGImage?, apply: @escaping (CutLook?, Bool) -> Void) {
        self.current = current; self.still = still; self.apply = apply
        _chosen = State(initialValue: current?.id)
        _strength = State(initialValue: current?.intensity ?? 1)
    }

    private var look: CutLook? { chosen.map { CutLook(id: $0, intensity: strength) } }
    /// Keep the camera's exact setting until the user adjusts the slider.
    private var previewKey: String { "\(chosen ?? "-")|\(strength.bitPattern)|\(picture == nil ? 0 : 1)" }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.08))
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    bigPicture
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            tile(id: nil, name: tr("None", "없음"))
                            ForEach(LookCatalog.all, id: \.id) { tile(id: $0.id, name: $0.name) }
                        }
                        .padding(.horizontal, 16)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(tr("Strength", "강도")).font(.subheadline).foregroundStyle(.secondary)
                            Slider(value: $strength, in: min(0.001, current?.intensity ?? 1)...1, step: 0.001)
                                .accessibilityIdentifier("lookStrength")
                            Text(strength, format: .percent.precision(.fractionLength(0...2))).font(.subheadline.monospacedDigit()).frame(minWidth: 52, alignment: .trailing)
                        }
                        .disabled(chosen == nil).opacity(chosen == nil ? 0.4 : 1)
                        Toggle(tr("Apply to every cut", "모든 컷에 적용"), isOn: $allCuts)
                            .font(.subheadline)
                            .accessibilityIdentifier("lookAll")
                        Text(tr("A cut with a filter is re-encoded when you save (other cuts stay untouched copies). The original video is never changed.",
                                "필터를 쓴 컷은 저장할 때 다시 인코딩됩니다(다른 컷은 원본 그대로 복사). 원본 영상은 바뀌지 않습니다."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 12).padding(.bottom, 16)
            }
        }
        .background(Color(white: 0.11))
        .preferredColorScheme(.dark)
        .task {
            guard let image = await still() else { return }
            picture = image; preview = image
            // the small pictures, one look after another, off the main thread
            for item in LookCatalog.all {
                if Task.isCancelled { return }
                let id = item.id
                let made = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                    guard let table = LookLibrary.look(id: id), let small = Self.scaled(image, side: 220) else { return nil }
                    return LookGrader(look: table, intensity: 1).graded(small)
                }.value
                if let made { thumbnails[id] = made }
            }
        }
        .task(id: previewKey) {
            guard let picture else { return }
            guard let look, let table = LookLibrary.look(id: look.id) else { preview = picture; return }
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled else { return }
            let made = await Task.detached(priority: .userInitiated) { LookGrader(look: table, intensity: look.intensity).graded(picture) }.value
            if !Task.isCancelled, let made { preview = made }
        }
    }

    private var header: some View {
        HStack {
            Button(tr("Cancel", "취소")) { dismiss() }.foregroundStyle(.secondary)
            Spacer()
            Text(tr("Filter", "필터")).font(.headline)
            Spacer()
            Button(tr("Apply", "적용")) { apply(look, allCuts); dismiss() }
                .fontWeight(.semibold).foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("lookApply")
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }

    private var bigPicture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous).fill(Color.black)
            if let preview {
                Image(decorative: preview, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
            } else {
                ProgressView()
            }
        }
        .frame(height: 190)
        .padding(.horizontal, 16)
        .accessibilityElement()
        .accessibilityIdentifier("lookPreview")
        .accessibilityLabel(chosen.map(LookCatalog.name) ?? tr("No filter", "필터 없음"))
    }

    private func tile(id: String?, name: String) -> some View {
        let selected = chosen == id
        return Button { chosen = id } label: {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous).fill(Color.white.opacity(0.08))
                    if let image = id.flatMap({ thumbnails[$0] }) ?? (id == nil ? picture : nil) {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    }
                }
                .frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous).stroke(selected ? Color.accentColor : .clear, lineWidth: 2.5))
                Text(name).font(.caption2).lineLimit(1).frame(width: 72)
                    .foregroundStyle(selected ? Color.accentColor : Color.white.opacity(0.85))
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id.map { "look-\($0)" } ?? "lookNone")
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// `image` drawn no larger than `side` on its longer edge.
    nonisolated private static func scaled(_ image: CGImage, side: CGFloat) -> CGImage? {
        let scale = min(1, side / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
