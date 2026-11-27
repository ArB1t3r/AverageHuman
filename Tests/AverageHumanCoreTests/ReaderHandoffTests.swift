import Foundation
import Testing
@testable import AverageHumanCore

struct ReaderHandoffTests {
    @Test func terminatedSurfaceCannotStayCachedAsVisible() {
        let stale = UUID(), replacement = UUID(), next = UUID()
        var state = ReaderHandoff()
        state.stage(stale)
        state.ready(stale)
        state.replace(stale, with: replacement)
        #expect(state.visible == replacement)
        #expect(state.target == replacement)
        #expect(!state.retains(stale))
        let staleAccepted = state.ready(stale)
        #expect(!staleAccepted)
        state.stage(next)
        state.replace(replacement, with: UUID())
        #expect(state.target == next)
    }
    @Test func repeatedProcessFailureDoesNotCreateRestartLoop() {
        var recovery = ReaderRecovery()
        let first = recovery.shouldRecoverAutomatically("a")
        let repeated = recovery.shouldRecoverAutomatically("a")
        let other = recovery.shouldRecoverAutomatically("b")
        #expect(first && !repeated && other)
    }

    @Test func recoveryBudgetReturnsOnlyAfterSustainedSuccessfulRendering() {
        var recovery = ReaderRecovery()
        let first = recovery.shouldRecoverAutomatically("a", now: 0)
        let neverReady = recovery.shouldRecoverAutomatically("a", now: 1000)
        #expect(first && !neverReady)
        recovery.didBecomeReady("a", now: 1000)
        recovery.didBecomeReady("a", now: 1050) // A duplicate readiness event cannot extend the clock.
        let tooSoon = recovery.shouldRecoverAutomatically("a", now: 1059)
        let healthy = recovery.shouldRecoverAutomatically("a", now: 1060)
        let repeated = recovery.shouldRecoverAutomatically("a", now: 1061)
        #expect(!tooSoon && healthy && !repeated)
    }
    @Test func selectingFailedPrefetchedSurfaceReplacesTheNavigationTarget() {
        var state = ReaderHandoff()
        let previous = UUID(), failed = UUID(), replacement = UUID()
        state.stage(previous)
        state.ready(previous)
        state.stage(failed)
        state.replace(failed, with: replacement)
        #expect(state.visible == previous)
        #expect(state.target == replacement)
        let accepted = state.ready(replacement)
        #expect(accepted && state.visible == replacement)
        let staleAccepted = state.ready(failed)
        #expect(!staleAccepted)
    }

    @Test func retainsOldSurfaceUntilNewOneIsReady() {
        var state = ReaderHandoff()
        let first = UUID(), next = UUID()
        state.stage(first)
        let committedFirst = state.ready(first)
        #expect(committedFirst)
        state.stage(next)
        #expect(state.visible == first)
        #expect(state.retains(first) && state.retains(next))
        let committedNext = state.ready(next)
        #expect(committedNext)
        #expect(state.visible == next && !state.retains(first))
    }
    @Test func rapidNavigationRejectsStaleCompletionAndReleasesSupersededPage() {
        var state = ReaderHandoff()
        let first = UUID(), abandoned = UUID(), latest = UUID()
        state.stage(first)
        state.stage(abandoned)
        state.stage(latest)
        let acceptedAbandoned = state.ready(abandoned)
        #expect(!acceptedAbandoned)
        #expect(state.visible == first && !state.retains(abandoned))
        let committedLatest = state.ready(latest)
        #expect(committedLatest)
        let acceptedOld = state.ready(first)
        #expect(!acceptedOld)
        #expect(state.visible == latest)
    }
    @Test func returnToStillVisiblePageNeedsNoReload() {
        var state = ReaderHandoff()
        let first = UUID(), next = UUID()
        state.stage(first)
        state.stage(next)
        state.stage(first)
        let committedFirst = state.ready(first)
        #expect(committedFirst && !state.retains(next))
        let acceptedNext = state.ready(next)
        #expect(!acceptedNext)
    }
}
