import Foundation
import Testing
@testable import GuitarPractice

/// Verifies that UI strings come from the string catalog, not from code.
struct LocalizationTests {
    @Test func plainKeyResolvesToItalianText() {
        let value = String(localized: "home.subtitle", bundle: .main)
        #expect(value == "Esercitati sui tuoi assoli")
    }

    @Test func interpolatedKeyResolvesAndKeepsArgument() {
        let value = String(localized: "home.schemaVersion \(7)", bundle: .main)
        #expect(value == "Versione modello dati: 7")
    }
}
