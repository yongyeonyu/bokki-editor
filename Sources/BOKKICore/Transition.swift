import Foundation

/// How a transition goes from one cut into the next. Every style renders only the overlap, like the dissolve; the
/// footage around it stays a copy. nil on a cut means a dissolve (projects from before the styles existed).
public enum TransitionStyle: String, Codable, CaseIterable, Sendable {
    case dissolve, fadeBlack, fadeWhite, slideLeft, slideRight, zoomIn, zoomOut, wipe

    public var title: String {
        switch self {
        case .dissolve: tr("Dissolve", "디졸브")
        case .fadeBlack: tr("Fade black", "검정 페이드")
        case .fadeWhite: tr("Fade white", "흰색 페이드")
        case .slideLeft: tr("Push left", "왼쪽 밀기")
        case .slideRight: tr("Push right", "오른쪽 밀기")
        case .zoomIn: tr("Zoom in", "확대")
        case .zoomOut: tr("Zoom out", "줌아웃")
        case .wipe: tr("Wipe", "와이프")
        }
    }
}
