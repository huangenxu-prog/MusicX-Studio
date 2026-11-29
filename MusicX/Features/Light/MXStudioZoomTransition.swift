import SwiftUI

/// NavigationStack path values retain a concrete route and its source identity.
/// Equality is by navigation entry, not the contents of an asynchronously loaded model.
struct MXStudioNavigationEntry: Hashable {
    let id = UUID()
    let route: MusicDiscoveryRoute
    let sourceID: String?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct MXStudioZoomActionKey: EnvironmentKey {
    static let defaultValue: (String, () -> Void) -> Void = { _, action in action() }
}
private struct MXStudioZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}
private struct MXStudioZoomSourceKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var mxStudioZoomAction: (String, () -> Void) -> Void {
        get { self[MXStudioZoomActionKey.self] }
        set { self[MXStudioZoomActionKey.self] = newValue }
    }
    var mxStudioZoomNamespace: Namespace.ID? {
        get { self[MXStudioZoomNamespaceKey.self] }
        set { self[MXStudioZoomNamespaceKey.self] = newValue }
    }
    var mxStudioZoomSource: String? {
        get { self[MXStudioZoomSourceKey.self] }
        set { self[MXStudioZoomSourceKey.self] = newValue }
    }
}

private struct MXStudioCoverSource: ViewModifier {
    @Environment(\.mxStudioZoomNamespace) private var namespace
    @Environment(\.mxStudioZoomSource) private var sourceID
    let radius: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if let namespace, let sourceID {
            content.matchedTransitionSource(id: sourceID, in: namespace)
        } else { content }
    }
}

extension View {
    func studioZoomCover(radius: CGFloat = 8) -> some View {
        modifier(MXStudioCoverSource(radius: radius))
    }
}

/// A stable ID for each visible source; only the artwork is marked when the
/// label also contains text. The actual animation belongs entirely to SwiftUI.
struct MXStudioZoomButton<Label: View>: View {
    var coverAspect: CGFloat? = nil
    var thumbnailSide: CGFloat? = nil
    let action: () -> Void
    let sourceID: String
    @ViewBuilder let label: () -> Label
    @Environment(\.mxStudioZoomAction) private var perform

    var body: some View {
        Button {
            perform(sourceID, action)
        } label: {
            Group {
                if coverAspect == nil && thumbnailSide == nil {
                    label().studioZoomCover(radius: 13)
                } else {
                    label()
                }
            }.environment(\.mxStudioZoomSource, sourceID)
        }.buttonStyle(.plain)
    }
}
