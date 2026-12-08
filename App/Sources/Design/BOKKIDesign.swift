import SwiftUI
import UIKit

// MARK: - Design tokens
//
// BOKKI Editor has two visual worlds and the tokens keep them apart on purpose:
//
//   • The **stage** (editor): always dark, pure black. The video floats in a void, so nothing
//     competes with the picture. White text, yellow for the selection, cyan for the magnet,
//     orange for anything that gets re-encoded.
//   • The **library** (album, projects, settings): follows the system appearance.
//     Material capsules over the content, system colours, the brand blue for actions.
//
// Every colour below is semantic: it says what it means, not what it looks like. A screen
// never names a literal colour; it asks for `BKColor.selection` and the palette decides.
//
// Rules that hold everywhere:
//   1. No `.system(size:)` in a view — pick a step from `BKFont`. (Two exceptions, both deliberate:
//      glyphs sized from a control's own diameter inside this folder, and the `Canvas` drawing in
//      the timeline, where a size is a function of pixels-per-second.)
//   2. No spacing literal — use `BKSpacing`. The grid is 4 pt.
//   3. Nothing tappable is smaller than `BKHit.min`.
//   4. Only `BKColor.selection` is ever yellow, only `BKColor.snap` is ever cyan.
//   5. A component that lives on the stage pins its colours to white; it never reads `label`,
//      because the stage is black whatever the device appearance is.

// MARK: - Palette

enum BKColor {
    // Brand and actions (Action Blue, after the Apple reference in DESIGN.md)
    /// The one action colour as ink: text, glyphs and outlines that mean "you can act here".
    /// The `AccentColor` asset: #0066CC in light, #2997FF in dark, so it reads on either surface.
    static let brand = Color.accentColor
    /// The same blue as a fill under white text: the Export pill, primary buttons, a picked chip,
    /// a numbered disc. Pinned to #0066CC in both appearances: the lighter dark-mode blue gives
    /// white text only 3:1, this one gives 5.6:1.
    static let brandFill = Color(red: 0.0, green: 0.4, blue: 0.8)
    /// A tinted wash of the brand for selected backgrounds and icon plates.
    static let brandWash = Color.accentColor.opacity(0.14)
    /// Text and glyphs drawn on top of `brandFill`.
    static let onBrand = Color.white

    // Text
    /// Primary text. Adapts: black in the light library, white on the dark stage.
    static let label = Color.primary
    /// Supporting text: captions, counts, section footers.
    static let labelSecondary = Color.secondary
    /// The quietest text that still has to be read (disabled is a state, not a colour).
    static let labelTertiary = Color.secondary.opacity(0.6)
    /// Text and glyphs drawn over video, always white with a shadow.
    static let onMedia = Color.white
    /// Supporting text on the stage: a field's label, a quiet action in a sheet bar.
    static let onMediaSecondary = Color.white.opacity(0.7)
    /// The quietest text that still has to be read on the stage (a one-line hint).
    static let onMediaTertiary = Color.white.opacity(0.5)

    // Surfaces
    /// The editor's canvas: pure black, no elevation at all.
    static let stage = Color.black
    /// The bars of the editor (top bar, toolbar).
    static let chrome = Color.black
    /// A screen of the library.
    static let surface = Color(.systemBackground)
    /// A raised block inside a screen (a sheet row, a tile placeholder).
    static let surfaceRaised = Color(.secondarySystemBackground)
    /// A subtle fill behind content: thumbnails that have not loaded, empty tracks.
    static let fill = Color(.tertiarySystemFill)
    /// A denser fill for chips that need to read as a shape.
    static let fillDense = Color(.secondarySystemFill)
    /// The inset under the text field of a stage sheet. Pinned white, not `fill`: the sheet is black
    /// whatever the appearance is, and a system fill would go invisible on it in light mode.
    static let stageField = Color.white.opacity(0.10)
    /// The capsule of a quiet stage control (a pill, a chip that is off).
    static let stageControl = Color.white.opacity(0.12)

    // Lines
    /// The hairline between two chrome bands on the stage.
    static let separator = Color.white.opacity(0.10)
    /// The hairline between rows of the library.
    static let separatorLibrary = Color(.separator)
    /// An outline around a block that has to be seen on any picture.
    static let stroke = Color.white.opacity(0.28)

    // Meaning (the edit grammar)
    /// The selected cut, the clip under the playhead. The only yellow in the app.
    static let selection = Color.yellow
    /// The magnet's guide line. The only cyan in the app.
    static let snap = Color.cyan
    /// Something the export will re-encode, or a value that was changed (speed, volume, dissolve).
    static let warning = Color.orange
    /// A deleted cut, a failed export.
    static let danger = Color.red
    /// A lossless copy, and a picked item in the album. One green, two jobs.
    static let success = Color(red: 0.0, green: 0.70, blue: 0.22)
    /// Picked in the album grid (alias of `success`, kept separate because the meaning differs).
    static let pick = success

    // Layer identity: a lane's colour tells you what the layer is, everywhere it appears.
    static let layerOverlay = Color.purple
    static let layerPicture = Color.pink
    static let layerSound = Color.blue
    static let layerText = Color.teal

    // States
    /// The wash over a disabled control.
    static let disabled = 0.35
    /// A scrim over video so white text stays readable.
    static let scrim = Color.black.opacity(0.55)
    /// The disc behind a small mark on a thumbnail (the × that removes a video). Denser than `scrim`
    /// because the glyph is 9 pt and has no shadow to lift it off a bright picture.
    static let badgeScrim = Color.black.opacity(0.65)
    /// A veil that pushes content back without hiding it (an unused cell, a deleted clip).
    static let veil = Color(.systemBackground).opacity(0.65)
}

// MARK: - Type

/// Eleven steps, and that is the whole scale. Weights are part of the step, so a screen
/// never picks a size and a weight separately.
enum BKFont {
    /// Decorative only: the mark on an empty screen.
    static let hero = Font.system(size: 44, weight: .light)
    /// A screen's own headline (an empty state). Semibold, not bold: big type stays calm.
    static let display = Font.system(size: 28, weight: .semibold)
    /// A sheet's title.
    static let title = Font.system(size: 22, weight: .semibold)
    /// The text you are writing, seen at reading size: the subtitle editor's field. Larger than
    /// `headline` and lighter than it, because it is content, not a label.
    static let input = Font.system(size: 20, weight: .medium)
    /// A primary button, a navigation label.
    static let headline = Font.system(size: 17, weight: .semibold)
    /// Running text.
    static let body = Font.system(size: 15)
    /// A compact action label (the Export pill, a top-bar chip).
    static let callout = Font.system(size: 14, weight: .semibold)
    /// A secondary action, a filter chip, a section header.
    static let subhead = Font.system(size: 13, weight: .semibold)
    /// A badge, a count, a supporting line.
    static let caption = Font.system(size: 12, weight: .medium)
    /// The label under a toolbar icon.
    static let micro = Font.system(size: 11, weight: .semibold)
    /// The smallest mark: a dissolve length, a clip order number.
    static let nano = Font.system(size: 9, weight: .bold)

    /// Time codes, always monospaced so digits do not shift the layout.
    static let mono = Font.system(size: 12, weight: .medium, design: .monospaced)
    /// Time codes that sit inside a small mark.
    static let monoSmall = Font.system(size: 10, design: .monospaced)
    /// The ruler's tick labels.
    static let ruler = Font.system(size: 10, design: .monospaced)
}

// MARK: - Spacing, radii, sizes

/// The 4 pt grid. Everything on a screen is a multiple of it.
enum BKSpacing {
    static let hair: CGFloat = 1
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum BKRadius {
    static let xs: CGFloat = 3
    static let sm: CGFloat = 5
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    /// A card: generous and soft, so it reads as one object (the progress card, the start tiles).
    static let xl: CGFloat = 18
    /// Anything round: use `Capsule()` and this number only for shapes that need a radius.
    static let pill: CGFloat = 999
}

/// Nothing tappable is smaller than `min`.
enum BKHit {
    static let min: CGFloat = 44
    /// A top-bar icon button.
    static let icon: CGFloat = 44
    /// A dense icon button inside a row.
    static let iconDense: CGFloat = 36
    /// The grab radius of a trim handle on the timeline.
    static let handle: CGFloat = 18
}

/// Fixed heights of the editor chrome. The timeline's own constants read from here.
enum BKLayout {
    static let topBar: CGFloat = 48
    static let toolRow: CGFloat = 64
    /// The line of guidance above the tools (two short lines of caption text fit).
    static let hintBar: CGFloat = 36
    static let tool: CGFloat = 56
    /// The width of one tool in a row that scrolls sideways: about four and a half fit beside the fixed ends on a
    /// phone, and the one cut off at the edge says there are more.
    static let scrollTool: CGFloat = 66
    /// Width of the fade at the right end of a scrolling tool row: the tool cut off there fades out, it shows no sliver.
    static let toolFade: CGFloat = 32
    /// The bar at the top of a stage sheet (cancel / title / done).
    static let sheetBar: CGFloat = 52
    static let ruler: CGFloat = 18
    static let strip: CGFloat = 88
    static let laneOverlay: CGFloat = 56
    static let laneSound: CGFloat = 52
    static let laneText: CGFloat = 48
    static let clipTile: CGFloat = 66
    static let clipTileAdd: CGFloat = 86
    /// The band above the timeline that holds the clip tiles. Taller than `strip` (the picture track).
    static let clipStrip: CGFloat = 96
    static let sheetPadding: CGFloat = 24
    static let screenPadding: CGFloat = 16
    /// The width of the property panel beside the preview in a wide landscape window (iPad).
    static let sidePanel: CGFloat = 360
}

/// The editor's sizes that grow in a wide window (regular horizontal size class: iPad full screen, the larger Split View
/// and Stage Manager windows). A narrow window keeps the phone's values (`BKLayout`), so it looks exactly like the phone.
/// `EditorView` chooses one and hands it down as `\.bkMetrics`.
struct BKMetrics: Equatable {
    var strip: CGFloat
    var laneOverlay: CGFloat
    var laneSound: CGFloat
    var laneText: CGFloat
    var clipTile: CGFloat
    var clipTileAdd: CGFloat
    var clipStrip: CGFloat
    var tool: CGFloat
    var toolRow: CGFloat
    var scrollTool: CGFloat
    /// The tool rows show every tool side by side instead of scrolling (they still scroll when the window is too narrow).
    var spreadsTools: Bool

    static let compact = BKMetrics(strip: BKLayout.strip, laneOverlay: BKLayout.laneOverlay, laneSound: BKLayout.laneSound,
                                   laneText: BKLayout.laneText, clipTile: BKLayout.clipTile, clipTileAdd: BKLayout.clipTileAdd,
                                   clipStrip: BKLayout.clipStrip, tool: BKLayout.tool, toolRow: BKLayout.toolRow,
                                   scrollTool: BKLayout.scrollTool, spreadsTools: false)
    static let regular = BKMetrics(strip: 120, laneOverlay: 72, laneSound: 68, laneText: 62, clipTile: 88, clipTileAdd: 112,
                                   clipStrip: 124, tool: 64, toolRow: 74, scrollTool: 80, spreadsTools: true)
}

extension EnvironmentValues {
    @Entry var bkMetrics: BKMetrics = .compact
}

// MARK: - Materials and motion

enum BKMaterial {
    /// A card or a floating chip over content.
    static let card: Material = .regularMaterial
    /// A denser material for things over video.
    static let chrome: Material = .ultraThinMaterial
    /// The bar behind a selection tray.
    static let bar: Material = .bar
}

enum BKMotion {
    /// A state change that should not be noticed: a chip turning on.
    static let quick = Animation.easeOut(duration: 0.18)
    /// A layout change the eye should follow: the timeline re-centring.
    static let standard = Animation.easeInOut(duration: 0.25)
    /// Something arriving: a new tile, a reorder landing.
    static let spring = Animation.spring(duration: 0.4)
    /// A message appearing and going away.
    static let toast = Animation.easeInOut(duration: 0.2)
    /// The scale a pressed button shrinks to (`BKPressStyle`).
    static let pressScale: CGFloat = 0.95
}

/// The one press response of the app: the control shrinks a little while the finger is down.
/// With Reduce Motion on it dims instead of moving.
struct BKPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? BKMotion.pressScale : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(BKMotion.quick, value: configuration.isPressed)
    }
}

// MARK: - Reusable shapes and modifiers

extension View {
    /// The app's signature shape: a pill filled with a colour.
    func bkPill(_ fill: Color = BKColor.fill) -> some View {
        padding(.horizontal, BKSpacing.md)
            .padding(.vertical, 7)
            .background(fill, in: Capsule())
    }

    /// The same pill, filled with material (for a control floating over content).
    func bkMaterialPill() -> some View {
        padding(.horizontal, BKSpacing.md)
            .padding(.vertical, 7)
            .background(BKMaterial.card, in: Capsule())
    }

    /// A material card with the standard corner.
    func bkCard(padding: CGFloat = BKSpacing.xl) -> some View {
        self.padding(padding)
            .background(BKMaterial.card, in: RoundedRectangle(cornerRadius: BKRadius.xl, style: .continuous))
    }

    /// A 0.5 pt line, for the edge of a chrome band.
    func bkHairline(_ edge: Edge = .top) -> some View {
        overlay(alignment: edge == .top ? .top : .bottom) {
            Rectangle().fill(BKColor.separator).frame(height: 0.5)
        }
    }

    /// Text that sits over video: white, with a shadow so any picture keeps it readable.
    func bkOverMedia() -> some View {
        foregroundStyle(BKColor.onMedia).shadow(color: .black.opacity(0.5), radius: 2)
    }
}
