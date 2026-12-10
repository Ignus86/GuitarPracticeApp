import Foundation
import Testing
@testable import GuitarPractice

/// Verifies that UI strings come from the string catalog, not from code.
struct LocalizationTests {
    @Test func plainKeyResolvesToItalianText() {
        #expect(String(localized: "library.title", bundle: .main) == "Libreria")
    }

    @Test func interpolatedKeysResolveAndKeepArguments() {
        #expect(String(localized: "practice.pass \(3)", bundle: .main) == "Giro 3")
        #expect(String(localized: "practice.speed \(80) \("96")", bundle: .main) == "Velocità 80% · 96 BPM")
    }

    @Test func everyAlertHasATranslatedTitleAndMessage() {
        let alerts: [AppAlert] = [.importFailed(.unsupportedFormat(fileExtension: "txt")), .importFailed(.noTracks),
                                  .importFailedGeneric, .saveFailed, .microphoneDenied, .pluginMissing, .pluginFailed,
                                  .audioStalled, .inputLost, .backingUnreadable, .backingFailed, .backingTooLong]
        for alert in alerts {
            let title = String(localized: alert.title), message = String(localized: alert.message)
            #expect(!title.contains("alert.") && !message.contains("alert."), "\(alert)")
        }
    }
}
