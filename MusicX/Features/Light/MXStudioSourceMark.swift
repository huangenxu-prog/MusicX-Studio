import SwiftUI

/// Indicates catalog provenance, not the audio resolver used for playback.
struct MXStudioSourceMark: View {
    let source: MusicSource?
    var tint: Color = .gray

    private var abbreviation: String? {
        switch source {
        case .qq: "Q"
        case .netease: "N"
        case .kugou: "G"
        case .kuwo: "W"
        case .migu: "M"
        default: nil
        }
    }

    var body: some View {
        if let abbreviation, let source {
            Text(abbreviation)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(tint)
                .frame(width: 15, height: 14)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 3))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(tint.opacity(0.23), lineWidth: 0.5) }
                .fixedSize()
                .accessibilityLabel("目录来源：" + source.displayName)
        }
    }
}
