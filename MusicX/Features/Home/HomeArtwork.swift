import SwiftUI
import UIKit

/// Studio uses approved artwork only. Missing images show a neutral native
/// placeholder instead of shipping a second legacy illustration catalog.
struct HomeArtwork: View {
    let name: String

    var body: some View {
        GeometryReader { proxy in
            Group {
                if !name.isEmpty, UIImage(named: name) != nil {
                    Image(name).resizable().interpolation(.high).scaledToFill()
                } else {
                    Color(uiColor: .systemGray5)
                        .overlay {
                            Image(systemName: "music.note")
                                .font(.system(size: min(proxy.size.width, proxy.size.height) * 0.35, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }
}
