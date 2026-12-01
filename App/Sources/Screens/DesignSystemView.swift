import BOKKICore
import SwiftUI

/// The design system, in the app: the palette, the type scale, the spacing grid and every component,
/// drawn with the same code the screens use. Open it from Settings → About, or launch with
/// `-design-system`.
///
/// This is the reference, not a picture of one: if a token or a component changes, this screen changes
/// with it, so it can never drift from the app.
struct DesignSystemView: View {
    @Environment(\.dismiss) private var dismiss
    var onClose: (() -> Void)?
    /// Opens scrolled to a section (`-design-system components`), so a screenshot can land on one.
    var initialSection: String?

    /// The stage-sheet specimen is live, not a picture of one: the field and the sliders below need
    /// something to write to.
    @State private var sampleSubtitle = ""
    @State private var sampleSize: Double = 0.08
    @FocusState private var sampleFocus: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: BKSpacing.xxl) {
                        intro.id("intro")
                        paletteSection(title: tr("Brand and actions", "브랜드와 액션"), swatches: brandSwatches).id("palette")
                        paletteSection(title: tr("Text", "텍스트"), swatches: textSwatches)
                        paletteSection(title: tr("Surfaces and lines", "표면과 선"), swatches: surfaceSwatches)
                        paletteSection(title: tr("Meaning", "의미"), swatches: meaningSwatches, note: tr("The edit grammar: yellow is only ever the selection, cyan only the magnet.", "편집의 문법: 노랑은 선택, 시안은 자석에만 씁니다."))
                        paletteSection(title: tr("Layers", "레이어"), swatches: layerSwatches, note: tr("A lane's colour follows the layer wherever it appears.", "레이어의 색은 어디서든 그 레이어를 따라갑니다."))
                        typeSection.id("type")
                        spacingSection.id("spacing")
                        radiusSection.id("radius")
                        componentsSection.id("components")
                        motionSection.id("motion")
                        rulesSection.id("rules")
                    }
                    .padding(.horizontal, BKLayout.screenPadding)
                    .padding(.vertical, BKSpacing.xl)
                }
                .onAppear {
                    guard let initialSection else { return }
                    // the lazy stack has to have measured the far sections before it can jump to one
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        proxy.scrollTo(initialSection, anchor: .top)
                    }
                }
            }
            .background(BKColor.surface)
            .navigationTitle(tr("Design system", "디자인 시스템"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Done", "완료")) { if let onClose { onClose() } else { dismiss() } }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("closeDesignSystem")
                }
            }
        }
    }

    // MARK: Intro

    private var intro: some View {
        VStack(alignment: .leading, spacing: BKSpacing.md) {
            Text(tr("Two worlds, one system", "두 개의 세계, 하나의 시스템")).font(BKFont.display)
            Text(tr("The editor is a stage: pure black, white text, and colour used only to say something about the edit. The library is a normal iOS screen: it follows the appearance, floats material over content and uses the brand blue for actions. The tokens below are the same in both — only the surface changes.",
                    "편집기는 무대입니다. 순수한 검정, 흰 글자, 그리고 편집에 대해 말할 때만 쓰는 색. 라이브러리는 평범한 iOS 화면입니다. 기기 설정을 따르고, 콘텐츠 위에 머티리얼을 띄우고, 액션에 브랜드 블루를 씁니다. 아래 토큰은 양쪽이 같고, 표면만 달라집니다."))
                .font(BKFont.body).foregroundStyle(BKColor.labelSecondary)
            HStack(spacing: BKSpacing.sm) {
                stageSample
                librarySample
            }
        }
    }

    private var stageSample: some View {
        VStack(alignment: .leading, spacing: BKSpacing.xs) {
            Text(tr("Stage", "무대")).font(BKFont.micro).foregroundStyle(BKColor.onMedia)
            Text("00:03 / 00:12").font(BKFont.mono).foregroundStyle(BKColor.selection)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BKSpacing.md)
        .background(BKColor.stage, in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
    }

    private var librarySample: some View {
        VStack(alignment: .leading, spacing: BKSpacing.xs) {
            Text(tr("Library", "라이브러리")).font(BKFont.micro).foregroundStyle(BKColor.label)
            Text(tr("12 selected", "12개 선택")).font(BKFont.caption).foregroundStyle(BKColor.labelSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BKSpacing.md)
        .background(BKMaterial.card, in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
    }

    // MARK: Palette

    private struct Swatch: Identifiable {
        let name: String
        let color: Color
        let note: String
        var id: String { name }
    }

    private var brandSwatches: [Swatch] {
        [
            Swatch(name: "brand", color: BKColor.brand, note: tr("the one action colour, as ink", "유일한 액션 색 (글자·선)")),
            Swatch(name: "brandFill", color: BKColor.brandFill, note: tr("the action colour under white text", "흰 글자 아래 채움")),
            Swatch(name: "brandWash", color: BKColor.brandWash, note: tr("selected background", "선택 배경")),
            Swatch(name: "onBrand", color: BKColor.onBrand, note: tr("text on brand", "브랜드 위 글자")),
        ]
    }

    private var textSwatches: [Swatch] {
        [
            Swatch(name: "label", color: BKColor.label, note: tr("primary", "기본")),
            Swatch(name: "labelSecondary", color: BKColor.labelSecondary, note: tr("supporting", "보조")),
            Swatch(name: "labelTertiary", color: BKColor.labelTertiary, note: tr("quietest", "가장 조용한")),
            Swatch(name: "onMedia", color: BKColor.onMedia, note: tr("over video", "영상 위")),
        ]
    }

    private var surfaceSwatches: [Swatch] {
        [
            Swatch(name: "stage", color: BKColor.stage, note: tr("editor canvas", "편집 캔버스")),
            Swatch(name: "surface", color: BKColor.surface, note: tr("a library screen", "라이브러리 화면")),
            Swatch(name: "surfaceRaised", color: BKColor.surfaceRaised, note: tr("a raised block", "올라온 블록")),
            Swatch(name: "fill", color: BKColor.fill, note: tr("placeholder", "자리 표시")),
            Swatch(name: "fillDense", color: BKColor.fillDense, note: tr("chip shape", "칩 모양")),
            Swatch(name: "separator", color: BKColor.separator, note: tr("hairline on the stage", "무대 위 구분선")),
        ]
    }

    private var meaningSwatches: [Swatch] {
        [
            Swatch(name: "selection", color: BKColor.selection, note: tr("selected cut", "선택한 컷")),
            Swatch(name: "snap", color: BKColor.snap, note: tr("magnet guide", "자석 안내선")),
            Swatch(name: "warning", color: BKColor.warning, note: tr("will re-encode", "재인코딩됨")),
            Swatch(name: "danger", color: BKColor.danger, note: tr("deleted, failed", "삭제·실패")),
            Swatch(name: "success", color: BKColor.success, note: tr("lossless copy, picked", "무손실 복사·선택")),
        ]
    }

    private var layerSwatches: [Swatch] {
        [
            Swatch(name: "layerOverlay", color: BKColor.layerOverlay, note: tr("overlay video", "오버레이 영상")),
            Swatch(name: "layerPicture", color: BKColor.layerPicture, note: tr("still picture", "사진")),
            Swatch(name: "layerSound", color: BKColor.layerSound, note: tr("sound", "소리")),
            Swatch(name: "layerText", color: BKColor.layerText, note: tr("subtitles", "자막")),
        ]
    }

    private func paletteSection(title: String, swatches: [Swatch], note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: BKSpacing.sm) {
            sectionTitle(title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: BKSpacing.sm)], spacing: BKSpacing.sm) {
                ForEach(swatches) { swatch in
                    VStack(alignment: .leading, spacing: BKSpacing.xs) {
                        RoundedRectangle(cornerRadius: BKRadius.sm, style: .continuous)
                            .fill(swatch.color)
                            .frame(height: 44)
                            .overlay(RoundedRectangle(cornerRadius: BKRadius.sm, style: .continuous).strokeBorder(BKColor.stroke, lineWidth: 0.5))
                        Text(swatch.name).font(BKFont.nano).foregroundStyle(BKColor.label).lineLimit(1).minimumScaleFactor(0.8)
                        Text(swatch.note).font(BKFont.nano).foregroundStyle(BKColor.labelSecondary).lineLimit(2)
                    }
                }
            }
            if let note { Text(note).font(BKFont.caption).foregroundStyle(BKColor.labelSecondary) }
        }
    }

    // MARK: Type

    private var typeSection: some View {
        VStack(alignment: .leading, spacing: BKSpacing.md) {
            sectionTitle(tr("Type", "타이포그래피"))
            Text(tr("Eleven steps. The weight belongs to the step, so a screen never picks size and weight separately.", "열한 단계. 굵기가 단계에 포함되어 있어 크기와 굵기를 따로 고르지 않습니다."))
                .font(BKFont.caption).foregroundStyle(BKColor.labelSecondary)
            VStack(alignment: .leading, spacing: BKSpacing.md) {
                typeRow("hero", BKFont.hero, tr("44 light · decorative", "44 라이트 · 장식"))
                typeRow("display", BKFont.display, tr("28 bold · screen headline", "28 볼드 · 화면 제목"))
                typeRow("title", BKFont.title, tr("22 semibold · sheet title", "22 세미볼드 · 시트 제목"))
                typeRow("input", BKFont.input, tr("20 medium · the text you write", "20 미디엄 · 쓰는 글"))
                typeRow("headline", BKFont.headline, tr("17 semibold · primary action", "17 세미볼드 · 주요 액션"))
                typeRow("body", BKFont.body, tr("15 regular · running text", "15 레귤러 · 본문"))
                typeRow("callout", BKFont.callout, tr("14 semibold · compact action", "14 세미볼드 · 압축 액션"))
                typeRow("subhead", BKFont.subhead, tr("13 semibold · chip, section", "13 세미볼드 · 칩·섹션"))
                typeRow("caption", BKFont.caption, tr("12 medium · badge, note", "12 미디엄 · 배지·설명"))
                typeRow("micro", BKFont.micro, tr("11 semibold · toolbar label", "11 세미볼드 · 도구 이름"))
                typeRow("nano", BKFont.nano, tr("9 bold · smallest mark", "9 볼드 · 가장 작은 표시"))
                HStack(spacing: BKSpacing.lg) {
                    Text("00:12.40").font(BKFont.mono)
                    Text("0:12").font(BKFont.monoSmall)
                    Text("0:00  0:05").font(BKFont.ruler)
                }
                .foregroundStyle(BKColor.label)
            }
        }
    }

    private func typeRow(_ token: String, _ font: Font, _ note: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(token).font(BKFont.nano).foregroundStyle(BKColor.labelSecondary).frame(width: 66, alignment: .leading)
            Text(tr("Bokki 0123", "복끼 0123")).font(font)
            Spacer(minLength: BKSpacing.sm)
            Text(note).font(BKFont.nano).foregroundStyle(BKColor.labelSecondary).multilineTextAlignment(.trailing)
        }
    }

    // MARK: Spacing and radius

    private var spacingSection: some View {
        VStack(alignment: .leading, spacing: BKSpacing.sm) {
            sectionTitle(tr("Spacing", "간격"))
            Text(tr("A 4 pt grid. Nothing sits off it.", "4pt 그리드. 어떤 것도 그리드를 벗어나지 않습니다."))
                .font(BKFont.caption).foregroundStyle(BKColor.labelSecondary)
            ForEach(Self.spacingSteps) { step in
                HStack(spacing: BKSpacing.sm) {
                    Text(step.name).font(BKFont.nano).foregroundStyle(BKColor.labelSecondary).frame(width: 34, alignment: .leading)
                    RoundedRectangle(cornerRadius: 2).fill(BKColor.brand).frame(width: step.value * 4, height: 10)
                    Text("\(Int(step.value))").font(BKFont.nano).foregroundStyle(BKColor.labelSecondary)
                }
            }
        }
    }

    private var radiusSection: some View {
        VStack(alignment: .leading, spacing: BKSpacing.sm) {
            sectionTitle(tr("Radius", "모서리"))
            HStack(spacing: BKSpacing.sm) {
                ForEach(Self.radiusSteps) { step in
                    VStack(spacing: BKSpacing.xs) {
                        RoundedRectangle(cornerRadius: step.value, style: .continuous).fill(BKColor.fillDense).frame(height: 44)
                            .overlay(RoundedRectangle(cornerRadius: step.value, style: .continuous).strokeBorder(BKColor.stroke, lineWidth: 0.5))
                        Text("\(step.name) \(Int(step.value))").font(BKFont.nano).foregroundStyle(BKColor.labelSecondary)
                    }
                }
                VStack(spacing: BKSpacing.xs) {
                    Capsule().fill(BKColor.fillDense).frame(height: 44)
                        .overlay(Capsule().strokeBorder(BKColor.stroke, lineWidth: 0.5))
                    Text(tr("pill", "필")).font(BKFont.nano).foregroundStyle(BKColor.labelSecondary)
                }
            }
        }
    }

    /// A named number from a scale, for the rows that show a scale as a scale.
    private struct ScaleStep: Identifiable {
        let name: String
        let value: CGFloat
        var id: String { name }
    }

    private static let spacingSteps: [ScaleStep] = [
        ScaleStep(name: "xxs", value: BKSpacing.xxs), ScaleStep(name: "xs", value: BKSpacing.xs),
        ScaleStep(name: "sm", value: BKSpacing.sm), ScaleStep(name: "md", value: BKSpacing.md),
        ScaleStep(name: "lg", value: BKSpacing.lg), ScaleStep(name: "xl", value: BKSpacing.xl),
        ScaleStep(name: "xxl", value: BKSpacing.xxl),
    ]

    private static let radiusSteps: [ScaleStep] = [
        ScaleStep(name: "xs", value: BKRadius.xs), ScaleStep(name: "sm", value: BKRadius.sm),
        ScaleStep(name: "md", value: BKRadius.md), ScaleStep(name: "lg", value: BKRadius.lg),
        ScaleStep(name: "xl", value: BKRadius.xl),
    ]

    // MARK: Components

    private var componentsSection: some View {
        VStack(alignment: .leading, spacing: BKSpacing.lg) {
            sectionTitle(tr("Components", "컴포넌트"))

            // the two biggest surfaces of the editor come first: they are what a screen is mostly made of
            componentBlock(tr("Transport", "트랜스포트")) {
                BKTransportRow(isPlaying: true,
                               actions: BKTransportActions(previousCut: {}, stepBack: {}, togglePlay: {},
                                                           stepForward: {}, nextCut: {}),
                               leading: { Text("00:03 / 00:12").font(BKFont.mono).foregroundStyle(BKColor.onMedia) },
                               trailing: {
                                   BKTransportButton(systemImage: "arrow.uturn.backward",
                                                     accessibilityLabel: tr("Undo", "되돌리기")) {}
                                   BKTransportButton(systemImage: "arrow.uturn.forward", isEnabled: false,
                                                     accessibilityLabel: tr("Redo", "다시 실행")) {}
                               })
                    .background(BKColor.stage)
                    .stageSample()
            }
            .id("transport")

            componentBlock(tr("Clip strip", "클립 스트립")) {
                HStack(spacing: BKSpacing.sm) {
                    BKClipTile(number: 1, duration: "0:05", isCurrent: true) { BKColor.surfaceRaised }
                    BKClipTile(number: 2, duration: "0:12") { BKColor.surfaceRaised }
                        .overlay(alignment: .topTrailing) {
                            BKRemoveBadge(accessibilityLabel: tr("Remove video 2", "영상 2 삭제")) {}
                                .padding(.trailing, -BKSpacing.xs).padding(.top, -BKSpacing.xs)
                        }
                    BKClipTile(number: 3, duration: "0:03", isDeleted: true) { BKColor.surfaceRaised }
                    BKAddTile {}
                }
                .padding(BKSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BKColor.stage)
                .stageSample()
            }

            componentBlock(tr("Stage sheet", "무대 시트")) {
                VStack(spacing: BKSpacing.md) {
                    BKSheetBar(title: tr("Subtitle", "자막"), onCancel: {}, onDone: {})
                    BKStageField(placeholder: tr("Enter subtitle", "자막 입력"), text: $sampleSubtitle,
                                 focus: $sampleFocus, autoFocus: false)
                    HStack(spacing: BKSpacing.md) {
                        BKStagePill(title: tr("Line break", "줄바꿈"), systemImage: "return")
                        BKStagePill(title: tr("System", "기본"), trailingImage: "chevron.up.chevron.down")
                        Spacer()
                    }
                    HStack(spacing: BKSpacing.sm) {
                        BKChip(title: tr("Background", "배경"), style: .solid, isSelected: true) {}
                        BKChip(title: tr("Outline", "테두리"), style: .solid) {}
                        Spacer()
                    }
                    BKSliderRow(value: $sampleSize, range: 0.02...0.2,
                                leadingImage: "textformat.size.smaller",
                                trailingImage: "textformat.size.larger",
                                accessibilityLabel: tr("Size", "크기"))
                    BKSliderRow(value: $sampleSize, range: 0.02...0.2, title: tr("Outline width", "테두리 굵기"))
                }
                .padding(BKSpacing.md)
                .background(BKColor.stage)
                // the real sheet forces a dark scheme (it is black whatever the device is); without
                // this the specimen draws `BKChip`'s appearance-dependent colours on black and lies
                .environment(\.colorScheme, .dark)
                .stageSample()
            }
            .id("stage-sheet")

            componentBlock(tr("Icon buttons", "아이콘 버튼")) {
                HStack(spacing: BKSpacing.md) {
                    BKIconButton(systemImage: "gearshape", accessibilityLabel: tr("Settings", "설정")) {}
                    BKIconButton(systemImage: "xmark", style: .plain, accessibilityLabel: tr("Close", "닫기")) {}
                    BKIconButton(systemImage: "eye", size: BKHit.iconDense, isActive: true, accessibilityLabel: tr("Show deleted cuts", "지운 클립 보기")) {}
                    BKIconButton(systemImage: "grid", isEnabled: false, accessibilityLabel: tr("Grid", "그리드")) {}
                }
                .padding(BKSpacing.sm)
                .background(BKColor.stage, in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
                .stageSample()
            }

            componentBlock(tr("Chips", "칩")) {
                HStack(spacing: BKSpacing.sm) {
                    BKChip(title: tr("All", "전체"), style: .solid, isSelected: true) {}
                    BKChip(title: tr("Edited", "편집됨"), style: .solid) {}
                    BKChip(title: tr("Group", "묶기"), systemImage: "rectangle.3.group") {}
                    BKChip(title: tr("On", "켬"), style: .quiet, isSelected: true) {}
                }
            }

            componentBlock(tr("Actions", "액션")) {
                VStack(spacing: BKSpacing.sm) {
                    BKPrimaryButton(title: tr("Export", "내보내기"), systemImage: "square.and.arrow.up") {}
                    BKPrimaryButton(title: tr("Working…", "작업 중…"), isLoading: true) {}
                    BKPrimaryButton(title: tr("Disabled", "비활성"), isEnabled: false) {}
                    BKSecondaryButton(title: tr("Restore purchase", "구매 복원")) {}
                }
            }

            componentBlock(tr("Toolbar", "툴바")) {
                VStack(spacing: 0) {
                    BKToolRow {
                        BKToolItem(systemImage: "scissors", title: tr("Edit", "편집")) {}
                        BKToolItem(systemImage: "music.note", title: tr("Audio", "오디오")) {}
                        BKToolItem(systemImage: "textformat", title: tr("Text", "텍스트")) {}
                        BKToolItem(systemImage: "aspectratio", title: tr("Frame", "비율"), isEnabled: false) {}
                    }
                    BKToolRow {
                        BKBackTool {}
                        BKToolRowDivider()
                        BKToolItem(systemImage: "scissors", title: tr("Split", "분할")) {}
                        BKToolItem(systemImage: "trash", title: tr("Delete", "삭제"), isEnabled: false) {}
                        BKToolItem(systemImage: "ellipsis", title: tr("More", "더 보기"), spokenTitle: tr("More clip tools", "컷 도구 더 보기")) {}
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
                .stageSample()
            }

            componentBlock(tr("Feedback", "피드백")) {
                VStack(spacing: BKSpacing.md) {
                    BKToast(text: tr("Cut deleted. Tap again to restore", "컷을 삭제했습니다. 다시 누르면 복원돼요"))
                        .allowsHitTesting(false)
                    BKToast(text: tr("The preview couldn't be built", "미리보기를 만들지 못했습니다"), isError: true)
                        .allowsHitTesting(false)
                    HStack(spacing: BKSpacing.sm) {
                        BKBadge(text: tr("Edited", "편집됨"), systemImage: "scissors")
                        BKBadge(text: "2.0×", tint: BKColor.warning, material: false)
                        BKBadge(text: tr("Deleted", "삭제됨"), tint: BKColor.danger, material: false)
                    }
                }
                .padding(BKSpacing.md)
                .frame(maxWidth: .infinity)
                .background(BKColor.stage, in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
                .stageSample()
            }

            componentBlock(tr("Busy and empty", "진행과 빈 상태")) {
                VStack(spacing: BKSpacing.lg) {
                    BKProgressCard(title: tr("Preparing the video…", "영상을 준비하는 중…"),
                                   detail: tr("Decoding with FFmpeg", "FFmpeg로 디코딩 중"),
                                   cancelTitle: tr("Cancel", "취소"), onCancel: {})
                    BKEmptyState(systemImage: "photo.badge.checkmark",
                                 title: tr("Edit the videos in your library", "앨범의 영상을 편집합니다"),
                                 message: tr("Your originals stay untouched.", "원본은 그대로 둡니다."),
                                 actionTitle: tr("Allow photo access", "사진 접근 허용"), action: {})
                }
            }

            componentBlock(tr("Content", "콘텐츠")) {
                VStack(alignment: .leading, spacing: BKSpacing.md) {
                    BKFeatureRow(systemImage: "scissors", text: tr("Frame-accurate lossless cuts", "프레임 단위 무손실 컷"))
                    BKFeatureRow(systemImage: "speedometer", text: tr("Speed from 0.25× to 16×", "0.25배~16배 속도"))
                    Divider()
                    BKSheetTitle(title: tr("Adjust clip", "클립 조정"), subtitle: tr("Speed, volume and fades", "속도·볼륨·페이드"))
                    Divider()
                    BKSectionFooter(text: tr("Footers explain the consequence of a setting, not what the switch is called.", "설명 문구는 스위치의 이름이 아니라 그 설정의 결과를 말합니다."))
                }
            }
        }
    }

    private func componentBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: BKSpacing.sm) {
            Text(title).font(BKFont.subhead).foregroundStyle(BKColor.labelSecondary)
            content()
        }
    }

    // MARK: Motion and rules

    private var motionSection: some View {
        VStack(alignment: .leading, spacing: BKSpacing.sm) {
            sectionTitle(tr("Motion", "모션"))
            VStack(alignment: .leading, spacing: BKSpacing.xs) {
                motionRow("quick", tr("0.18 s ease-out — a state change you should not notice", "0.18초 이즈아웃 — 눈에 띄지 않아야 하는 상태 변화"))
                motionRow("standard", tr("0.25 s ease-in-out — the timeline re-centring", "0.25초 이즈인아웃 — 타임라인 재정렬"))
                motionRow("spring", tr("0.4 s spring — something arriving", "0.4초 스프링 — 새로 도착하는 것"))
                motionRow("toast", tr("0.2 s — a message appearing", "0.2초 — 메시지 등장"))
            }
        }
    }

    private func motionRow(_ token: String, _ note: String) -> some View {
        HStack(alignment: .top, spacing: BKSpacing.sm) {
            Text(token).font(BKFont.monoSmall).foregroundStyle(BKColor.brand).frame(width: 62, alignment: .leading)
            Text(note).font(BKFont.caption).foregroundStyle(BKColor.labelSecondary)
        }
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: BKSpacing.sm) {
            sectionTitle(tr("Rules", "규칙"))
            VStack(alignment: .leading, spacing: BKSpacing.sm) {
                rule(tr("A screen arranges components; it never restyles them.", "화면은 컴포넌트를 배치할 뿐, 다시 꾸미지 않습니다."))
                rule(tr("Colour carries meaning. Yellow is the selection, cyan the magnet, orange a re-encode, red a loss.", "색은 의미를 담습니다. 노랑은 선택, 시안은 자석, 주황은 재인코딩, 빨강은 손실입니다."))
                rule(tr("Only the brand blue is an action. Everything else is a state.", "액션은 브랜드 블루뿐입니다. 나머지는 모두 상태입니다."))
                rule(tr("Nothing tappable is smaller than 44 pt; a toolbar cell is 56 pt tall.", "누를 수 있는 것은 44pt보다 작지 않고, 툴바 셀은 높이 56pt입니다."))
                rule(tr("Every string exists in English and Korean at the call site, through tr().", "모든 문자열은 호출 지점에서 tr()로 영어와 한국어를 함께 가집니다."))
                rule(tr("Text over video is white with a shadow — never a grey that depends on the picture.", "영상 위 글자는 그림자가 있는 흰색입니다. 영상에 따라 달라지는 회색은 쓰지 않습니다."))
            }
        }
    }

    private func rule(_ text: String) -> some View {
        HStack(alignment: .top, spacing: BKSpacing.sm) {
            Circle().fill(BKColor.brand).frame(width: 5, height: 5).padding(.top, 6)
            Text(text).font(BKFont.caption).foregroundStyle(BKColor.label)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(BKFont.title).padding(.top, BKSpacing.sm)
    }
}

private extension View {
    /// A sample of the stage needs an edge of its own: it is black in every appearance, so in dark
    /// mode it would otherwise melt into the page and look like a gap in the guide.
    func stageSample() -> some View {
        overlay {
            RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        }
    }
}
