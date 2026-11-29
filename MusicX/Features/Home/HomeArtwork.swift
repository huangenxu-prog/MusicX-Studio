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
                    MXStudioPlaceholder(kind: .playlist)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }
}
