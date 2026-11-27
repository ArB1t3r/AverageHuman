import AverageHumanCore
import WebKit

@MainActor
enum ReaderNetworkGate {
    private static var task: Task<WKContentRuleList?, Never>?
    static func rule() async -> WKContentRuleList? {
        if let task { return await task.value }
        let pending = Task { @MainActor in
            await withCheckedContinuation { continuation in
                WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "averagehuman-speculative-no-network-v1",
                    encodedContentRuleList: WarmReaderPolicy.blockRules
                ) { rule, _ in continuation.resume(returning: rule) }
            }
        }
        task = pending
        return await pending.value
    }
}
