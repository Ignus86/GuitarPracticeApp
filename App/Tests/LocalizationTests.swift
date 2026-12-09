import Foundation
import Testing
@testable import GuitarPractice

/// Verifies that UI strings come from the string catalog, not from code.
struct LocalizationTests {
    @Test func homeTitleIsLocalized() {
        let value = String(localized: "home.subtitle", bundle: .main)
        #expect(value != "home.subtitle")
        #expect(value == "Esercitati sui tuoi assoli")
    }
}
