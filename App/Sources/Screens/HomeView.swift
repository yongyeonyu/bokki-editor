import BOKKICore
import SwiftUI

/// The first screen: an empty editor. Everything else (the video library, projects, settings) opens from here and can be closed again.
struct HomeView: View {
    @Environment(ProStore.self) private var pro
    let onPick: () -> Void
    let onProjects: () -> Void
    let onSettings: () -> Void
    let onTrial: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            topBar
            preview
            readout
            timelineRow
            toolbar
        }
        .padding(.bottom, 6)
        .background(Color(.systemBackground))
    }

    private var topBar: some View {
        HStack {
            Button(action: onProjects) { Image(systemName: "folder").frame(width: 44, height: 44) }
                .glass().accessibilityLabel(tr("Projects", "프로젝트")).accessibilityIdentifier("openProjects")
            Spacer()
            if pro.isTrialActive && !pro.isPro {
                Button(action: onTrial) {
                    Label(tr("Trial · \(pro.trialDaysLeft)d left", "체험 · \(pro.trialDaysLeft)일 남음"), systemImage: "clock").font(.footnote).padding(.horizontal, 12).padding(.vertical, 8)
                }
                .tint(.primary).background(.regularMaterial, in: Capsule())
            }
            Spacer()
            Button(action: onSettings) { Image(systemName: "gearshape").frame(width: 44, height: 44) }
                .glass().accessibilityLabel(tr("Settings", "설정")).accessibilityIdentifier("openSettings")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemFill))
            VStack(spacing: 14) {
                Image(systemName: "film.stack").font(.system(size: 44)).foregroundStyle(.secondary)
                Text(tr("Pick a video to start editing", "편집할 영상을 골라 시작하세요")).font(.headline).multilineTextAlignment(.center)
                Text(tr("Your originals are never changed.", "원본은 절대 바뀌지 않습니다.")).font(.footnote).foregroundStyle(.secondary)
                Button(action: onPick) {
                    Label(tr("Pick a video", "영상 고르기"), systemImage: "plus").font(.headline).padding(.horizontal, 22).padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent).accessibilityIdentifier("pickVideo")
            }
            .padding(24)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var readout: some View {
        HStack(spacing: 14) {
            Text("0:00.00").font(.system(.callout, design: .monospaced)).fontWeight(.medium)
            Text(tr("Total 0:00.00", "전체 0:00.00")).foregroundStyle(.secondary)
            Text(tr("Kept 0:00.00", "남김 0:00.00")).foregroundStyle(.secondary)
        }
        .font(.system(.caption, design: .monospaced))
        .opacity(0.5)
        .padding(.bottom, 6)
    }

    private var timelineRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "play.fill").font(.title3).frame(width: 40, height: 60)
                .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 8)).opacity(0.4)
            Button(action: onPick) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).foregroundStyle(.secondary)
                    Label(tr("Add a video", "영상 추가"), systemImage: "plus.circle.fill").font(.subheadline).foregroundStyle(Color.accentColor)
                }
                .frame(height: 60)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            tool("scissors", tr("Split", "분할"))
            tool("trash", tr("Delete", "삭제"))
            tool("speedometer", tr("Adjust", "속도·볼륨"))
            tool("chevron.left", tr("−1 frame", "이전 프레임"))
            tool("chevron.right", tr("+1 frame", "다음 프레임"))
            tool("arrow.uturn.backward", tr("Undo", "되돌리기"))
            tool("arrow.uturn.forward", tr("Redo", "다시 실행"))
            tool("arrow.left.and.right", tr("Fit", "맞춤"))
        }
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func tool(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 18))
            Text(title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .opacity(0.3)
        .accessibilityHidden(true)
    }
}

private extension View {
    func glass() -> some View { self.tint(.primary).background(.regularMaterial, in: Circle()) }
}
