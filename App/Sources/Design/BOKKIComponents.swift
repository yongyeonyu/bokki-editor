import BOKKICore
import SwiftUI

// MARK: - Components
//
// The whole app is built out of these. A screen arranges them and says what they do; it never
// restyles them. If a screen needs something this file does not have, the thing belongs here —
// not in the screen.

// MARK: Buttons

/// A round icon button: the most common control in the app.
///
/// `.material` is the library's look (a material circle over content, so its glyph follows the
/// appearance). `.plain` is the stage's — and the stage is always black, so its glyph is pinned to
/// white instead of following the ambient colour scheme. A stage component that reads `.primary`
/// turns black on black the moment it is drawn anywhere else, which is exactly what happened the
/// first time this file was rendered in the style guide.
struct BKIconButton: View {
    enum Style: Equatable { case material, plain }

    let systemImage: String
    var size: CGFloat = BKHit.icon
    var style: Style = .material
    /// Drawn at full strength (the control is doing something: the grid is on, the cut is shown).
    var isActive = false
    var isEnabled = true
    var accessibilityLabel: String?
    var accessibilityValue: String?
    var accessibilityID: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .medium))
                .frame(width: size, height: size)
                .foregroundStyle(foreground)
                .background { if style == .material { Circle().fill(BKMaterial.card) } }
                .contentShape(Circle())
        }
        .buttonStyle(BKPressStyle())
        .tint(.primary)
        .disabled(!isEnabled)
        // a material circle stays on screen when it is off — only its glyph fades. Dimming the
        // circle too leaves a black hole on the stage, which reads as a missing control.
        .opacity(style == .plain && !isEnabled ? BKColor.disabled : 1)
        .accessibilityLabel(accessibilityLabel ?? "")
        .accessibilityValue(accessibilityValue ?? "")
        .accessibilityIdentifier(accessibilityID ?? "")
    }

    private var foreground: Color {
        switch style {
        case .material: isEnabled ? (isActive ? BKColor.label : BKColor.labelSecondary) : BKColor.labelTertiary
        case .plain: isActive ? BKColor.onMedia : BKColor.onMedia.opacity(0.62)
        }
    }
}

/// A pill of text: a filter, a count, a status. `solid` is the chosen one (filled with the label
/// colour), `material` is a floating control, `quiet` is an inline toggle.
struct BKChip: View {
    enum Style: Equatable { case solid, material, quiet }
    /// A chevron goes after the text (a menu); a glyph goes before it (an icon + label).
    enum ImagePlacement: Equatable { case leading, trailing }

    let title: String
    var systemImage: String?
    var style: Style = .material
    var isSelected = false
    var isEnabled = true
    var imagePlacement: ImagePlacement = .leading
    var accessibilityID: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: BKSpacing.xs + 1) {
                if let systemImage, imagePlacement == .leading { glyph(systemImage) }
                Text(title).font(BKFont.subhead).lineLimit(1)
                if let systemImage, imagePlacement == .trailing { glyph(systemImage) }
            }
            .padding(.horizontal, BKSpacing.md)
            .frame(height: BKHit.iconDense)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(BKPressStyle())
        .tint(.primary)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : BKColor.disabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(accessibilityID ?? "")
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 10, weight: .bold))
    }

    private var foreground: Color {
        switch style {
        case .solid: isSelected ? BKColor.surface : BKColor.label
        case .material: BKColor.label
        case .quiet: isSelected ? BKColor.brand : BKColor.labelSecondary
        }
    }

    private var background: AnyShapeStyle {
        switch style {
        case .solid: AnyShapeStyle(isSelected ? BKColor.label : BKColor.fillDense)
        case .material: AnyShapeStyle(BKMaterial.card)
        case .quiet: AnyShapeStyle(isSelected ? BKColor.brandWash : Color.clear)
        }
    }
}

/// The one filled action of a screen. `compact` is the top-bar pill; `regular` is a sheet's call to action.
///
/// Disabled does not mean "the same button at 35%": that leaves white-on-blue text that fails
/// contrast and looks like a rendering bug. It swaps to the neutral fill and a dim label instead,
/// so the shape stays put while the emphasis drops.
struct BKPrimaryButton: View {
    enum Size: Equatable { case regular, compact }

    let title: String
    var systemImage: String?
    var size: Size = .regular
    /// A call to action in a sheet fills the width; a pill in a bar does not.
    var fillsWidth = true
    var isEnabled = true
    var isLoading = false
    var accessibilityID: String?
    let action: () -> Void

    var body: some View {
        Button {
            // while it is working the button must keep its full colour: disabling it would dim the
            // very state the spinner is announcing. Taps are swallowed instead.
            guard !isLoading else { return }
            action()
        } label: {
            HStack(spacing: BKSpacing.sm) {
                if isLoading { ProgressView().tint(BKColor.onBrand) }
                else if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(size == .compact ? BKFont.callout : BKFont.headline)
            .foregroundStyle(isEnabled ? BKColor.onBrand : BKColor.labelTertiary)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: size == .compact ? BKHit.iconDense : BKHit.icon)
            .padding(.horizontal, size == .compact ? BKSpacing.md : BKSpacing.lg)
            .background(isEnabled ? BKColor.brandFill : BKColor.fillDense, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(BKPressStyle())
        .disabled(!isEnabled)
        .accessibilityValue(isLoading ? tr("Working", "작업 중") : "")
        .accessibilityIdentifier(accessibilityID ?? "")
    }
}

/// A quiet action next to a primary one.
struct BKSecondaryButton: View {
    let title: String
    var isEnabled = true
    var accessibilityID: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BKFont.headline)
                .frame(maxWidth: .infinity)
                .frame(height: BKHit.icon)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(!isEnabled)
        .accessibilityIdentifier(accessibilityID ?? "")
    }
}

// MARK: Toolbar

/// One item of the editor's bottom row: glyph over a one-word label. The whole cell is the target.
///
/// Like every stage component the text is pinned white — the row sits on `BKColor.chrome`, which is
/// black whatever the device appearance is. `isOn` adds a wash behind the cell so the tool that is
/// currently driving the timeline can be seen at a glance.
struct BKToolItem: View {
    let systemImage: String
    let title: String
    var isEnabled = true
    /// The tool is showing its own state (the eye that hides deleted cuts is off).
    var isOn = false
    /// A shorter name for VoiceOver and the tests, when the visible label is abbreviated.
    var spokenTitle: String?
    var accessibilityID: String?
    /// Called when the tool is tapped while it is off, so the screen can say why (a dimmed tool never swallows a tap in silence).
    var onDisabledTap: (() -> Void)?
    let action: () -> Void
    @Environment(\.bkMetrics) private var metrics

    var body: some View {
        Button(action: action) {
            VStack(spacing: BKSpacing.xs + 1) {
                Image(systemName: systemImage).font(.system(size: 20))
                Text(title).font(BKFont.micro).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .frame(height: metrics.tool)
            .foregroundStyle(BKColor.onMedia)
            .background(isOn ? AnyShapeStyle(Color.white.opacity(0.10)) : AnyShapeStyle(Color.clear),
                        in: RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(.white)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : BKColor.disabled)
        .accessibilityLabel(spokenTitle ?? title)
        .accessibilityIdentifier(accessibilityID ?? "")
        // the button itself stays disabled (VoiceOver and the tests read it as dimmed); a clear layer over it takes the tap
        .overlay {
            if !isEnabled, let onDisabledTap {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: onDisabledTap).accessibilityHidden(true)
            }
        }
    }
}

/// One line of guidance above the tools: what can be done in the state the edit is in (docs/UX-MODEL.md). The whole bar
/// is one button that opens the guide, so its hit area is the bar, not the small question mark.
struct BKHintBar: View {
    let symbol: String
    let text: String
    /// The name of the state, read by the tests as the element's value.
    var stateID = ""
    var accessibilityID: String?
    let onHelp: () -> Void

    var body: some View {
        Button(action: onHelp) {
            HStack(spacing: BKSpacing.sm) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(BKColor.onMediaSecondary)
                    .frame(width: 18)
                Text(text).font(BKFont.caption).foregroundStyle(BKColor.onMediaSecondary)
                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "questionmark.circle").font(.system(size: 15)).foregroundStyle(BKColor.onMediaTertiary)
            }
            .padding(.horizontal, BKSpacing.md)
            .frame(height: BKLayout.hintBar)
            .background(BKColor.stageField, in: RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, BKSpacing.sm)
        .padding(.bottom, BKSpacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityValue(stateID)
        .accessibilityHint(tr("Opens the guide", "사용법을 엽니다"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(accessibilityID ?? "")
    }
}

/// The bar the tools sit in. Equal widths, a hairline on top so the timeline does not bleed into it.
struct BKToolRow<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.bkMetrics) private var metrics

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, BKSpacing.xs + 2)
            .frame(height: metrics.toolRow)
            .background(BKColor.chrome)
            .bkHairline(.top)
    }
}

/// A tool row whose tools scroll sideways between two ends that stay put: the way back (on a second-level row) at the
/// left, undo and redo at the right. Each tool is `BKLayout.scrollTool` wide, so the one cut off at the edge shows that
/// the row goes on. A row that fits does not bounce.
struct BKScrollingToolRow<Leading: View, Tools: View, Trailing: View>: View {
    /// Which row this is. A different row starts from its first tool: without this the new row kept the old one's
    /// scroll offset and opened with its first tools off-screen.
    var row: String = ""
    @ViewBuilder var leading: Leading
    @ViewBuilder var tools: Tools
    @ViewBuilder var trailing: Trailing
    /// More tools wait past the right edge: a › says the row slides (test.md 2-9 (g), a beginner did not find them).
    @State private var moreToTheRight = false
    @Environment(\.bkMetrics) private var metrics

    var body: some View {
        HStack(spacing: 0) {
            leading
            if metrics.spreadsTools {
                // a wide window (iPad): every tool in view, nothing to find by scrolling; the scrolling row is the
                // fallback when the window is too narrow for all of them
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { tools }.frame(maxWidth: .infinity)
                    scrollingTools
                }
            } else {
                scrollingTools
            }
            trailing
        }
        .padding(.horizontal, BKSpacing.xs + 2)
        .frame(height: metrics.toolRow)
        .background(BKColor.chrome)
        .bkHairline(.top)
    }

    private var scrollingTools: some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) { tools }
            }
            .id(row)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.x + g.containerSize.width < g.contentSize.width - BKLayout.toolFade - 4
            } action: { _, more in
                withAnimation(BKMotion.quick) { moreToTheRight = more }
            }
            // the tool cut off at the right edge fades out instead of showing a sliver of its label; at the end of the
            // row the margin keeps the last tool clear of the fade
            .contentMargins(.trailing, BKLayout.toolFade, for: .scrollContent)
            .mask(
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .clear, location: 0.55)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: BKLayout.toolFade)
                }
            )
            .overlay(alignment: .trailing) {
                if moreToTheRight {
                    Image(systemName: "chevron.compact.right")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(BKColor.onMedia.opacity(0.75))
                        .padding(.trailing, 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
    }
}

/// The way back out of a second-level tool row.
struct BKBackTool: View {
    var accessibilityID: String?
    let action: () -> Void
    @Environment(\.bkMetrics) private var metrics

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(BKColor.onMedia)
                .frame(maxWidth: .infinity)
                .frame(height: metrics.tool)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(.white)
        .accessibilityLabel(tr("Back", "뒤로"))
        .accessibilityIdentifier(accessibilityID ?? "")
    }
}

/// The separator between the back arrow and the tools of a second-level row.
struct BKToolRowDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 28)
    }
}

// MARK: Transport

/// What the five transport controls do. Grouped rather than passed as five trailing closures, so the
/// row's call site reads as a list of actions instead of a wall of braces.
struct BKTransportActions {
    var previousCut: () -> Void
    var stepBack: () -> Void
    var togglePlay: () -> Void
    var stepForward: () -> Void
    var nextCut: () -> Void
}

/// One control of the transport. Its width and glyph size follow from what it does — a jump button is
/// narrower than play — so a caller names the action and never picks a number.
///
/// The glyph sizes are numbers here and not `BKFont` steps: this is the deliberate "glyph sized from
/// its own control" exception, and it is kept in one place instead of in the screen.
struct BKTransportButton: View {
    enum Kind: Equatable {
        /// To the previous / next cut.
        case jump
        /// One frame back / forward.
        case step
        /// Play and pause: the one large control of the row.
        case play
        /// Undo, redo, full screen.
        case action
    }

    let systemImage: String
    var kind: Kind = .action
    var isEnabled = true
    var accessibilityLabel: String?
    var accessibilityID: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: glyphSize, weight: glyphWeight))
                .foregroundStyle(BKColor.onMedia)
                .frame(width: width, height: BKHit.icon)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        // the row is on the stage: a control that is off fades, it does not lose its place
        .opacity(isEnabled ? 1 : BKColor.disabled)
        .accessibilityLabel(accessibilityLabel ?? "")
        .accessibilityIdentifier(accessibilityID ?? "")
    }

    private var glyphSize: CGFloat {
        switch kind {
        case .jump: 12
        case .step: 13
        case .play: 22
        case .action: 14
        }
    }

    private var glyphWeight: Font.Weight {
        switch kind {
        case .step: .bold
        case .action: .medium
        case .jump, .play: .regular
        }
    }

    private var width: CGFloat {
        switch kind {
        case .jump: 28
        case .step: 26
        case .play: 44
        case .action: 32
        }
    }
}

/// The row under the preview: what the playhead is on at the left, the transport in the middle,
/// undo / redo / full screen at the right.
///
/// The centre is a `ZStack` layer, so the transport stays put no matter how wide the two sides get.
/// The five controls are fixed here — this is the editor's one transport, and the UI tests look it up
/// by these identifiers — while the two sides are slots.
struct BKTransportRow<Leading: View, Trailing: View>: View {
    var isPlaying: Bool
    var actions: BKTransportActions
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ZStack {
            // each side gets the room beside the transport and no more, so a long label shrinks or is cut short
            // instead of running under the buttons (iPhone SE, long file names, large text)
            HStack(spacing: BKSpacing.xs) {
                leading.frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: Self.transportWidth)
                trailing.frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(spacing: 0) {
                BKTransportButton(systemImage: "backward.end.fill", kind: .jump,
                                  accessibilityLabel: tr("Previous clip", "이전 클립"),
                                  accessibilityID: "clipBack", action: actions.previousCut)
                BKTransportButton(systemImage: "chevron.left", kind: .step,
                                  accessibilityLabel: tr("Previous frame", "이전 프레임"),
                                  accessibilityID: "frameBack", action: actions.stepBack)
                BKTransportButton(systemImage: isPlaying ? "pause.fill" : "play.fill", kind: .play,
                                  accessibilityLabel: isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"),
                                  accessibilityID: "playPause", action: actions.togglePlay)
                BKTransportButton(systemImage: "chevron.right", kind: .step,
                                  accessibilityLabel: tr("Next frame", "다음 프레임"),
                                  accessibilityID: "frameForward", action: actions.stepForward)
                BKTransportButton(systemImage: "forward.end.fill", kind: .jump,
                                  accessibilityLabel: tr("Next clip", "다음 클립"),
                                  accessibilityID: "clipForward", action: actions.nextCut)
            }
        }
        .tint(BKColor.onMedia)
        .padding(.horizontal, BKSpacing.md)
        .frame(height: BKHit.icon)
    }

    /// The five controls side by side (jump, step, play, step, jump).
    static var transportWidth: CGFloat { 28 + 26 + 44 + 26 + 28 }
}

// MARK: Clip strip

/// A video's tile in the strip above the timeline: a still, its length, its place in the order and,
/// when the playhead is inside it, a yellow ring.
///
/// It is a surface, not a button: the strip wraps it in the tap that jumps there and in the drag that
/// reorders it. The × is a sibling of that button rather than a child of it, or it would never see a tap.
struct BKClipTile<Thumbnail: View>: View {
    /// The number on the badge: the video's place in the order, counting from 1.
    let number: Int
    let duration: String
    /// The playhead is inside this video.
    var isCurrent = false
    /// Every cut of this video is deleted, so the tile is veiled.
    var isDeleted = false
    /// Just added: it pulses once while the strip scrolls it into view.
    var isFresh = false
    @ViewBuilder var thumbnail: Thumbnail
    @Environment(\.bkMetrics) private var metrics

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            BKColor.fillDense
            thumbnail
            if isDeleted { BKColor.veil }
            Text(duration)
                .font(BKFont.monoSmall)
                .foregroundStyle(BKColor.onMedia)
                .shadow(radius: 2)
                .padding(BKSpacing.xs)
        }
        .frame(width: metrics.clipTile, height: metrics.clipTile)
        .clipShape(RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous))
        .overlay(alignment: .topLeading) {
            Text("\(number)")
                .font(BKFont.micro)
                .foregroundStyle(BKColor.onMedia)
                .frame(width: 18, height: 18)
                .background(BKColor.brandFill, in: Circle())
                .padding(3)
        }
        .overlay {
            RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous)
                .stroke(isCurrent ? BKColor.selection : Color.clear, lineWidth: 3)
        }
        .scaleEffect(isFresh ? 1.06 : 1)
        .animation(BKMotion.spring, value: isFresh)
    }
}

/// The dashed "+" at the end of the strip: add more videos to the same edit.
struct BKAddTile: View {
    var accessibilityLabel: String = tr("Add videos", "영상 추가")
    var accessibilityID: String?
    let action: () -> Void
    @Environment(\.bkMetrics) private var metrics

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(BKFont.title)
                .foregroundStyle(BKColor.brand)
                .frame(width: metrics.clipTileAdd, height: metrics.clipTileAdd)
                .overlay {
                    RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous)
                        .strokeBorder(BKColor.brand.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityID ?? "")
    }
}

/// The small × on a tile's corner: take that video out of the edit. The hit area is wider than the
/// circle, so it can be tapped without landing on the tile underneath.
struct BKRemoveBadge: View {
    var accessibilityLabel: String
    var accessibilityID: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(BKFont.nano)
                .foregroundStyle(BKColor.onMedia)
                .frame(width: 18, height: 18)
                .background(BKColor.badgeScrim, in: Circle())
                // the disc stays 18 pt so it does not cover the tile; the target under it is the
                // dense floor. Anything larger starts eating the tile's own tap.
                .frame(width: BKHit.iconDense, height: BKHit.iconDense)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityID ?? "")
    }
}

// MARK: Stage sheets

/// The top bar of a sheet that lives on the stage: the way out on the left, what this is, and the one
/// filled action on the right. The sheet keeps its own dismiss and its own push, so the bar only
/// reports the two taps.
struct BKSheetBar: View {
    let title: String
    var cancelTitle: String = tr("Cancel", "취소")
    var doneTitle: String = tr("Done", "완료")
    var doneID: String?
    var onCancel: () -> Void
    var onDone: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            // a text button sizes itself to its label, which on a 52 pt bar leaves a target 17 pt tall:
            // the frame below is what makes it tappable, not what makes it visible
            Button(cancelTitle, action: onCancel)
                .font(BKFont.callout)
                .foregroundStyle(BKColor.onMediaSecondary)
                .frame(minHeight: BKHit.min)
                .contentShape(Rectangle())
            Spacer(minLength: BKSpacing.sm)
            Text(title)
                .font(BKFont.callout)
                .foregroundStyle(BKColor.onMedia)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: BKSpacing.sm)
            BKPrimaryButton(title: doneTitle, size: .compact, fillsWidth: false,
                            accessibilityID: doneID, action: onDone)
        }
        .padding(.horizontal, BKSpacing.lg)
        .frame(height: BKLayout.sheetBar)
    }
}

/// The text you are writing, at the top of a stage sheet: content at reading size on an inset that is
/// pinned white, because the sheet is black whatever the device appearance is.
///
/// The focus state is passed in: the sheet re-focuses the field after a line break, so the sheet owns it.
struct BKStageField: View {
    let placeholder: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var lineLimit: ClosedRange<Int> = 2...6
    var autoFocus = true
    var accessibilityID: String?
    /// Where the typing cursor is (for the split at the cursor); nil when the caller does not need it.
    var selection: Binding<TextSelection?>? = nil

    var body: some View {
        field
            .font(BKFont.input)
            .lineLimit(lineLimit)
            .focused(focus)
            .padding(BKSpacing.md)
            .background(BKColor.stageField, in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
            .accessibilityIdentifier(accessibilityID ?? "")
            .onAppear { if autoFocus { focus.wrappedValue = true } }
    }

    @ViewBuilder private var field: some View {
        if let selection {
            TextField(placeholder, text: $text, selection: selection, axis: .vertical)
        } else {
            TextField(placeholder, text: $text, axis: .vertical)
        }
    }
}

/// A quiet control on the stage: a translucent white capsule with an optional glyph on either side.
/// It is a surface, not a button — wrap it in a `Button` or a `Menu`, so one shape serves both.
struct BKStagePill: View {
    let title: String
    var systemImage: String?
    var trailingImage: String?
    /// A font name is previewed in its own face, so the pill takes the font it should draw with.
    var textFont: Font = BKFont.callout
    var height: CGFloat = BKHit.iconDense

    var body: some View {
        HStack(spacing: BKSpacing.xs) {
            if let systemImage { Image(systemName: systemImage).font(BKFont.subhead) }
            Text(title).font(textFont).lineLimit(1)
            if let trailingImage { Image(systemName: trailingImage).font(BKFont.nano) }
        }
        .foregroundStyle(BKColor.onMedia)
        .padding(.horizontal, BKSpacing.md)
        .frame(height: height)
        .background(BKColor.stageControl, in: Capsule())
    }
}

/// A slider on the stage, with a label or a pair of glyphs beside it. The glyphs stand in for the
/// label on a size row, where "smaller / larger" reads faster than the word for it.
struct BKSliderRow: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var title: String?
    var leadingImage: String?
    var trailingImage: String?
    var accessibilityLabel: String?

    var body: some View {
        HStack(spacing: BKSpacing.sm) {
            if let title {
                Text(title).font(BKFont.subhead).foregroundStyle(BKColor.onMediaSecondary)
            }
            if let leadingImage {
                Image(systemName: leadingImage).font(BKFont.subhead).foregroundStyle(BKColor.onMediaSecondary)
            }
            Slider(value: $value, in: range)
                .tint(BKColor.onMedia)
                .accessibilityLabel(accessibilityLabel ?? title ?? "")
            if let trailingImage {
                Image(systemName: trailingImage).font(BKFont.headline).foregroundStyle(BKColor.onMediaSecondary)
            }
        }
    }
}

// MARK: Feedback

/// A message over the stage. Error toasts are red and stay longer; the caller decides how long.
struct BKToast: View {
    let text: String
    var isError = false

    var body: some View {
        HStack(spacing: BKSpacing.sm) {
            if isError { Image(systemName: "exclamationmark.triangle.fill") }
            // the id goes on the text, not the row: a container id would make the message one opaque
            // element, and the UI tests look the toast up by its wording
            Text(text).accessibilityIdentifier("toast")
        }
        .font(BKFont.caption)
        .foregroundStyle(BKColor.onMedia)
        .padding(.horizontal, BKSpacing.md)
        .padding(.vertical, 7)
        .background(isError ? AnyShapeStyle(BKColor.danger.opacity(0.85)) : AnyShapeStyle(Color.white.opacity(0.18)), in: Capsule())
    }
}

/// A small mark that says something about what it sits on: "Edited", a duration, a count.
struct BKBadge: View {
    let text: String
    var systemImage: String?
    var tint: Color = BKColor.label
    var material: Bool = true

    var body: some View {
        HStack(spacing: BKSpacing.xxs + 1) {
            if let systemImage { Image(systemName: systemImage).font(BKFont.nano) }
            Text(text).font(BKFont.nano)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(material ? AnyShapeStyle(BKMaterial.chrome) : AnyShapeStyle(tint.opacity(0.16)), in: Capsule())
    }
}

/// A card that says the app is busy and, when it can be stopped, offers the way out.
struct BKProgressCard: View {
    let title: String
    var detail: String?
    var cancelTitle: String?
    var onCancel: (() -> Void)?
    var accessibilityID: String?

    var body: some View {
        VStack(spacing: BKSpacing.md) {
            ProgressView().controlSize(.large)
            Text(title).font(BKFont.caption).multilineTextAlignment(.center)
            if let detail { Text(detail).font(BKFont.caption).foregroundStyle(BKColor.labelSecondary).multilineTextAlignment(.center) }
            if let cancelTitle, let onCancel {
                // `.large` is what gives a bordered button a 44 pt target; at the default size it is ~30
                Button(cancelTitle, action: onCancel).buttonStyle(.bordered).controlSize(.large).font(BKFont.subhead)
            }
        }
        .bkCard(padding: 20)
        .frame(maxWidth: 260)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(accessibilityID ?? "")
    }
}

/// A screen with nothing in it yet: a mark, a sentence, and at most one way forward.
struct BKEmptyState: View {
    let systemImage: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: BKSpacing.lg) {
            Image(systemName: systemImage).font(BKFont.hero).foregroundStyle(BKColor.brand)
            Text(title).font(BKFont.title).multilineTextAlignment(.center)
            if let message {
                Text(message).font(BKFont.body).foregroundStyle(BKColor.labelSecondary).multilineTextAlignment(.center)
                    .padding(.horizontal, BKSpacing.xxl)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.borderedProminent).font(BKFont.headline)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: Content blocks

/// A line of a list that leads with an icon in the brand colour (a short list of benefits or steps).
struct BKFeatureRow: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label {
            Text(text).font(BKFont.body)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(BKColor.brand).frame(width: 26)
        }
    }
}

/// A sheet's title block: what this is, and one line about why it is here.
struct BKSheetTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: BKSpacing.xs) {
            Text(title).font(BKFont.title)
            if let subtitle { Text(subtitle).font(BKFont.body).foregroundStyle(BKColor.labelSecondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The text under a Form section. Settings uses this so the wording keeps the same voice and size
/// everywhere, instead of each section inventing its own footnote.
struct BKSectionFooter: View {
    let text: String

    var body: some View {
        Text(text).font(BKFont.caption).foregroundStyle(BKColor.labelSecondary)
    }
}

/// A sheet that is short on purpose (the preview stays in view above it), at any text size: the fixed height at the
/// usual sizes; taller, and pullable to full height, at larger sizes; full height with its content scrolling at the
/// accessibility sizes, so nothing is cut off.
struct BKSheetHeight: ViewModifier {
    let height: CGFloat
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        if size.isAccessibilitySize {
            ScrollView { content }.presentationDetents([.large])
        } else if size > .large {
            let grow: CGFloat = size >= .xxxLarge ? 1.3 : (size >= .xxLarge ? 1.2 : 1.1)
            content.presentationDetents([.height(height * grow), .large])
        } else {
            content.presentationDetents([.height(height)])
        }
    }
}

extension View {
    func bkSheetHeight(_ height: CGFloat) -> some View { modifier(BKSheetHeight(height: height)) }
}

// MARK: Panels

extension EnvironmentValues {
    /// Set while a sheet's content is drawn in the editor's property panel (a wide window, iPad) instead of a sheet: its
    /// Cancel / Done close the panel through this.
    @Entry var bkPanelClose: (() -> Void)? = nil
}

/// The `dismiss` of a view that is shown either as a sheet or in the editor's property panel: closes whichever it is in.
/// Declared like the system one (`private var dismiss = BKDismiss()`), called the same way (`dismiss()`).
struct BKDismiss: DynamicProperty {
    @Environment(\.dismiss) private var system
    @Environment(\.bkPanelClose) private var panel

    func callAsFunction() {
        if let panel { panel() } else { system() }
    }
}
