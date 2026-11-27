import Testing
@testable import AverageHumanCore

struct ImageRetryPolicyTests {
    @Test func onlyReopeningTriggersAndRapidNavigationIsThrottled() {
        var policy = ImageRetryPolicy()
        let events: [(Bool, Double, Bool)] = [
            (false, 0, false), (true, 1, false), // First opening uses normal loading.
            (true, 20, false), (false, 21, false), (true, 22, true),
            (true, 100, false), // Staying open never retries, even after cooldown.
            (false, 101, false), (true, 102, true),
            (false, 103, false), (true, 104, false), // Rapid reopening is throttled.
            (true, 200, false), // Cooldown expiry is not a trigger.
            (false, 201, false), (true, 202, true)
        ]
        for (visible, time, expected) in events {
            let result = policy.setPresented(visible, now: time)
            #expect(result == expected)
        }
    }
}
