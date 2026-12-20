import BOKKICore
import SwiftUI

/// The first screen, while the edit has no video yet (docs/UX-MODEL.md): what the app does in three steps, one main
/// action (choose videos), practice with the samples, the edits to go on with, and the way to the guide. It replaces the
/// editor's empty bars and rows: someone who has never edited sees what to do, not a row of dimmed tools.
struct StartScreen: View {
    let library: PhotoLibrary
    var recentProjects: [EditProject] = []
    /// The sample clips are being opened directly from the bundle.
    var addingSamples = false
    let onChoose: () -> Void
    let onAlbum: () -> Void
    let onSamples: () -> Void
    var onOpenProject: ((EditProject) -> Void)?
    var onProjects: (() -> Void)?
    let onHelp: () -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: BKSpacing.xl) {
                    Spacer(minLength: 0)
                    header
                    steps
                    actions
                    if !recentProjects.isEmpty, let onOpenProject {
                        RecentProjectsStrip(library: library, projects: recentProjects, onOpen: onOpenProject, onAll: onProjects)
                    }
                    helpLink
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var header: some View {
        VStack(spacing: BKSpacing.sm) {
            Text("BOKKI  ·  B for Beginner").font(BKFont.subhead).foregroundStyle(BKColor.onMediaSecondary)
            Text(tr("Make a video.\nKeep every moment.", "영상 편집,\n처음이어도 괜찮아요."))
                .font(BKFont.display).foregroundStyle(BKColor.onMedia)
                .multilineTextAlignment(.center).minimumScaleFactor(0.8)
            Text(tr("Replay and restore removed scenes at any time.", "지운 장면도 언제든 다시 보고 복원할 수 있어요."))
                .font(BKFont.body).foregroundStyle(BKColor.onMediaSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, BKSpacing.xl)
        .accessibilityElement(children: .combine)
    }

    /// Choose → delete → save: the whole job, as a picture.
    private var steps: some View {
        HStack(alignment: .top, spacing: BKSpacing.xs) {
            step(1, "photo.on.rectangle.angled", tr("Choose", "고르기"), tr("Videos and photos", "영상과 사진 선택"))
            arrow
            step(2, "scissors", tr("Delete", "지우기"), tr("The parts you don't need", "필요 없는 부분 삭제"))
            arrow
            step(3, "square.and.arrow.down", tr("Save", "저장"), tr("A new video in your library", "새 영상으로 앨범에"))
        }
        .padding(.horizontal, BKSpacing.lg)
        .frame(maxWidth: 420)
    }

    private func step(_ number: Int, _ symbol: String, _ title: String, _ caption: String) -> some View {
        VStack(spacing: BKSpacing.sm) {
            Image(systemName: symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(BKColor.onMedia)
                .frame(width: 60, height: 60)
                .background(BKColor.stageControl, in: RoundedRectangle(cornerRadius: BKRadius.xl, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text("\(number)").font(BKFont.micro).foregroundStyle(BKColor.onBrand)
                        .frame(width: 20, height: 20).background(BKColor.brandFill, in: Circle())
                        .offset(x: -6, y: -6)
                }
            Text(title).font(BKFont.subhead).foregroundStyle(BKColor.onMedia)
            Text(caption).font(BKFont.micro).foregroundStyle(BKColor.onMediaSecondary)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Step \(number): \(title). \(caption)", "\(number)단계: \(title). \(caption)"))
    }

    private var arrow: some View {
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BKColor.onMediaTertiary)
            .frame(height: 60)
            .accessibilityHidden(true)
    }

    private var actions: some View {
        VStack(spacing: BKSpacing.md) {
            BKPrimaryButton(title: tr("Start with videos & photos", "영상·사진으로 시작하기"), systemImage: "plus", accessibilityID: "startWithScenes", action: onChoose)
            Button(tr("Browse video albums", "영상 앨범에서 고르기"), action: onAlbum)
                .accessibilityIdentifier("addFirstVideos")
            Button(action: onSamples) {
                HStack(spacing: BKSpacing.sm) {
                    if addingSamples { ProgressView().tint(.white) } else { Image(systemName: "sparkles") }
                    Text(tr("One-minute sample walkthrough", "샘플로 1분 만에 배워보기"))
                }
                .font(BKFont.callout).foregroundStyle(BKColor.onMedia)
                .frame(maxWidth: .infinity).frame(height: BKHit.min)
                .background(BKColor.stageControl, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(addingSamples)
            .accessibilityHint(tr("Opens six sample videos without accessing Photos.", "사진 접근 없이 샘플 영상 6개를 여기서 엽니다."))
            .accessibilityIdentifier("trySamples")
            Text(tr("Practice without giving access to Photos.", "사진 접근 없이 연습할 수 있어요."))
                .font(BKFont.caption).foregroundStyle(BKColor.onMediaSecondary)
        }
        .padding(.horizontal, BKSpacing.xl)
        .frame(maxWidth: 420)
    }

    private var helpLink: some View {
        Button(action: onHelp) {
            HStack(spacing: BKSpacing.xs + 2) {
                Image(systemName: "questionmark.circle")
                Text(tr("How to use", "사용법 보기"))
            }
            .font(BKFont.subhead).foregroundStyle(BKColor.onMediaSecondary)
            .frame(height: BKHit.min).padding(.horizontal, BKSpacing.lg)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("openHelp")
    }
}
