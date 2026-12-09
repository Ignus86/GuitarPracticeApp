import SwiftUI
import TabModel

/// Placeholder root screen. Replaced by the library / practice flow in step 9.
struct RootView: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("home.title")
                .font(.largeTitle)
                .accessibilityIdentifier("home.title")
            Text("home.subtitle")
                .foregroundStyle(.secondary)
            Text("home.schemaVersion \(TabModelInfo.schemaVersion)")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        }
        .padding()
    }
}

#Preview {
    RootView()
}
