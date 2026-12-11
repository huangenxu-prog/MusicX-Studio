import SwiftUI
import SafariServices

/// Independent entry: it never reads or writes the Studio library or requests
/// a Studio stream address. The official site owns browsing and playback.
struct YouTubeMusicLibraryEntry: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 27))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 3) {
                    Text("YouTube Music")
                        .font(.system(size: 16, weight: .semibold))
                    Text("独立音乐专区 · 官方服务")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(15)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("YouTube Music 独立音乐专区")
    }
}

struct YouTubeMusicLibrary: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        // Fixed, first-party HTTPS origin. No injected scripts, scraped data,
        // external proxy, stream extraction or custom playback credentials.
        let url = URL(string: "https://music.youtube.com/")!
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        private let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            dismiss()
        }
    }
}
