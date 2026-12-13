import SwiftUI

/// The JICompanion wordmark, in the variant that suits the current appearance.
struct Wordmark: View {
    @Environment(\.colorScheme) private var scheme

    private var image: NSImage? {
        Bundle.main.url(forResource: scheme == .dark ? "Wordmark-light" : "Wordmark-dark", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    }

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().scaledToFit().accessibilityLabel("JICompanion")
        } else {
            Text("JICompanion").font(.headline)
        }
    }
}
