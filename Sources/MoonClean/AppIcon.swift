import AppKit
import SwiftUI

enum AppIcon {
    static var image: NSImage? {
        guard let url = Bundle.main.url(forResource: "MoonClean", withExtension: "icns") else { return nil }
        return NSImage(contentsOf: url)
    }
}

struct AppIconView: View {
    var size: CGFloat = 30
    var body: some View {
        Group {
            if let image = AppIcon.image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "moon.fill").resizable().scaledToFit().foregroundStyle(Theme.green)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}
