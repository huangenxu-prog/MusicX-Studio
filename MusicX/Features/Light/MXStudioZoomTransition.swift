import SwiftUI

/// Retains the existing overlay navigation. A card supplies its measured cover
/// rectangle, not a guessed screen location. No changes to detail page layout.
struct MXStudioZoomContext {
    let routeID: String
    let source: CGRect
    let viewport: CGRect
}

private struct MXStudioZoomActionKey: EnvironmentKey {
    static let defaultValue: (CGRect, () -> Void) -> Void = { _, action in action() }
}

extension EnvironmentValues {
    var mxStudioZoomAction: (CGRect, () -> Void) -> Void {
        get { self[MXStudioZoomActionKey.self] }
        set { self[MXStudioZoomActionKey.self] = newValue }
    }
}

/// Button with exactly the same label layout as its previous plain Button.
/// For grid tiles, only the cover rectangle is the transition source.
struct MXStudioZoomButton<Label: View>: View {
    var coverAspect: CGFloat? = nil
    var thumbnailSide: CGFloat? = nil
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.mxStudioZoomAction) private var perform
    @State private var bounds: CGRect = .zero

    var body: some View {
        Button {
            var source = bounds
            if let thumbnailSide {
                source = CGRect(x: bounds.minX, y: bounds.midY - thumbnailSide / 2,
                                width: thumbnailSide, height: thumbnailSide)
            } else if let coverAspect, coverAspect > 0 {
                source.size.height = min(bounds.height, bounds.width / coverAspect)
            }
            perform(source, action)
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            bounds = frame
        }
    }
}

private struct MXStudioZoomClip: Shape {
    var visibleHeight: CGFloat
    var radius: CGFloat
    var bleed: CGFloat

    func path(in rect: CGRect) -> Path {
        let clipped = CGRect(x: rect.minX - bleed, y: rect.minY - bleed,
                             width: rect.width + 2 * bleed,
                             height: visibleHeight + 2 * bleed)
        return Path(roundedRect: clipped, cornerRadius: radius)
    }
}

/// Uniform scale prevents the album art and text from stretching. Animate the
/// visible height independently to morph the small cover into a portrait page.
private struct MXStudioZoomModifier: AnimatableModifier {
    let context: MXStudioZoomContext
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = min(max(progress, 0), 1)
        let width = max(context.viewport.width, 1)
        let height = max(context.viewport.height, 1)
        let startScale = min(1, max(0.01, context.source.width / width))
        let scale = startScale + (1 - startScale) * t
        let startHeight = min(height, context.source.height / startScale)
        let visibleHeight = startHeight + (height - startHeight) * t
        let dx = (context.source.minX - context.viewport.minX) * (1 - t)
        let dy = (context.source.minY - context.viewport.minY) * (1 - t)
        return content
            .clipShape(MXStudioZoomClip(visibleHeight: visibleHeight,
                                        radius: (1 - t) * 9 / startScale,
                                        bleed: 100 * t))
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: dx, y: dy)
            .opacity(Double(min(1, 0.78 + t * 0.22)))
    }
}

extension AnyTransition {
    static func studioCoverZoom(_ context: MXStudioZoomContext) -> AnyTransition {
        .modifier(active: MXStudioZoomModifier(context: context, progress: 0),
                  identity: MXStudioZoomModifier(context: context, progress: 1))
    }
}
