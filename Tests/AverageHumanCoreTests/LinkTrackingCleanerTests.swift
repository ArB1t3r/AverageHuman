import Foundation
import Testing
@testable import AverageHumanCore

private func cleaner() throws -> LinkTrackingCleaner {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try LinkTrackingCleaner(ruleData: Data(contentsOf: root.appendingPathComponent("Resources/LinkCleaning/rules.json")))
}

struct LinkTrackingCleanerTests {
@Test func removesOnlyKnownTrackingAndPreservesExactRetainedBytes() throws {
    let original = URL(string: "https://example.com/article?q=a+b&%75tm_source=email&q=a%20b&fbclid=abc#section?utm_source=keep")!
    #expect(try cleaner().clean(original).absoluteString == "https://example.com/article?q=a+b&q=a%20b#section?utm_source=keep")
    #expect(try cleaner().clean(URL(string: "https://example.com/?utm_source=a&utm_source=b&gclid=c")!).absoluteString == "https://example.com/")
    #expect(try cleaner().clean(URL(string: "https://example.com/?ref=friend&id=1&campaign=legitimate&fbclid=c")!).absoluteString == "https://example.com/?ref=friend&id=1&campaign=legitimate")
}

@Test func protectsSignedAuthenticationUnsubscribeAndOpaqueLinks() throws {
    for value in [
        "https://example.com/download?X-Amz-Signature=secret&utm_source=email",
        "https://example.com/download?sig=secret&fbclid=x",
        "https://example.com/unsubscribe?utm_source=email&mc_eid=user",
        "https://example.com/login?utm_source=email",
        "https://example.com/?access_token=secret&utm_source=email",
        "https://links.account.chime.com/ls/click?upn=u001.opaque&utm_source=email",
        "https://example.com/redirect?url=https%3A%2F%2Fother.example%2F%3Futm_source%3Dx&fbclid=y",
        "https://accounts.google.com/?utm_source=email",
        "https://github.com/project?utm_source=email",
        "https://user:pass@example.com/?utm_source=email",
        "mailto:person@example.com?subject=utm_source=email"
    ] {
        let url = URL(string: value)!
        #expect(try cleaner().clean(url) == url)
    }
}

@Test func cleaningDisabledByDefaultAndSettingIsSynced() {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let original = URL(string: "https://example.com/?utm_source=email")!
    #expect(LinkTrackingCleaner.destination(for: original, defaults: defaults) == original)
    #expect(ConfigurationSnapshot.preferenceKeys.contains(LinkTrackingCleaner.preferenceKey))
}

}
