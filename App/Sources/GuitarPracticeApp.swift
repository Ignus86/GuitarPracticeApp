import SwiftUI

/// App entry point. Composition root only: wires modules together, no business logic.
@main
struct GuitarPracticeApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
