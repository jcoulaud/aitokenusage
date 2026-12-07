import AITokenUsageCore
import AppKit
import SwiftUI

/// A provider's official logo.
struct ProviderMark: View {
    let provider: Provider
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let image = NSImage(named: logoName) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }

    /// The logo in the app's resources, from `Resources/Logos`.
    private var logoName: String {
        switch provider {
        case .claude: "claude"
        case .codex: colorScheme == .dark ? "codex-dark" : "codex-light"
        case .antigravity: "antigravity"
        }
    }
}
