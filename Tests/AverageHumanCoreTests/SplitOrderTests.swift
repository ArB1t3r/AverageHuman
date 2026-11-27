import Testing
@testable import AverageHumanCore

struct SplitOrderTests {
    @Test func moveBothDirectionsAndBuiltins() {
        let tabs: [InboxSplit] = [.everything, .tag("A"), .tag("B"), .other]
        #expect(InboxSplit.moving(.everything, onto: .other, in: tabs) == [.tag("A"), .tag("B"), .other, .everything])
        #expect(InboxSplit.moving(.other, onto: .everything, in: tabs) == [.other, .everything, .tag("A"), .tag("B")])
        #expect(InboxSplit.moving(.tag("missing"), onto: .other, in: tabs) == tabs)
    }
    @Test func hiddenTabsKeepOrderAndNewTabsAppend() {
        let keys = [InboxSplit.other, .tag("B"), .everything, .tag("A")].map(\.orderKey)
        #expect(InboxSplit.ordered([.everything, .tag("A"), .other], keys: keys) == [.other, .everything, .tag("A")])
        #expect(InboxSplit.ordered([.everything, .tag("A"), .tag("B"), .tag("New"), .other], keys: keys) == [.other, .tag("B"), .everything, .tag("A"), .tag("New")])
        #expect(InboxSplit.tag("Other").orderKey != InboxSplit.other.orderKey)
    }
}
