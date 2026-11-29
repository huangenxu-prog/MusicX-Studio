import SwiftUI

enum MXArtworkKind { case song, album, playlist, artist }

/// Lightweight, resolution-independent placeholder art; no additional bundled images.
struct MXStudioPlaceholder: View {
    var kind: MXArtworkKind = .song
    var variant: Int = 0

    private var index: Int { ((variant % 5) + 5) % 5 }
    private var palette: (Color, Color) {
        switch index {
        case 0: (Color(red: 0.95, green: 0.94, blue: 0.92), Color(red: 0.79, green: 0.78, blue: 0.75))
        case 1: (Color(red: 0.31, green: 0.32, blue: 0.33), Color(red: 0.15, green: 0.16, blue: 0.17))
        case 2: (Color(red: 0.80, green: 0.83, blue: 0.76), Color(red: 0.57, green: 0.63, blue: 0.55))
        case 3: (Color(red: 0.96, green: 0.90, blue: 0.86), Color(red: 0.83, green: 0.69, blue: 0.61))
        default: (Color(red: 0.75, green: 0.80, blue: 0.86), Color(red: 0.52, green: 0.59, blue: 0.69))
        }
    }
    private var glyph: String {
        switch kind {
        case .artist: "person.fill"
        case .album: "opticaldisc"
        case .playlist: "music.note.list"
        case .song: ["opticaldisc", "circle", "waveform", "music.note", "waveform.path"][index]
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let colors = palette
            ZStack {
                LinearGradient(colors: [colors.0, colors.1], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(.white.opacity(0.12))
                    .frame(width: side * 0.82).offset(x: side * 0.28, y: side * 0.32)
                Circle().stroke(.white.opacity(0.19), lineWidth: max(0.5, side * 0.007))
                    .frame(width: side * 0.69)
                Image(systemName: glyph)
                    .font(.system(size: side * (kind == .artist ? 0.40 : 0.34), weight: .light))
                    .foregroundStyle(index == 1 ? Color.white.opacity(0.74) : Color.white.opacity(0.84))
                    .shadow(color: .black.opacity(0.12), radius: side * 0.018, y: side * 0.012)
            }
            .frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
        .accessibilityHidden(true)
    }
}
