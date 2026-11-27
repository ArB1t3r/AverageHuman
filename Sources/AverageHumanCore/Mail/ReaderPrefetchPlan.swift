import Foundation

/// Small ordered window; current and forward navigation win over backtracking.
public enum ReaderPrefetchPlan {
    public static func indices(count: Int, selected: Int, reading: Bool) -> [Int] {
        guard count > 0, selected >= 0, selected < count else { return [] }
        let forward = reading ? 6 : 5
        let backward = reading ? 2 : 1
        var result = [selected]
        if selected + 1 < count {
            result += Array((selected + 1)...min(count - 1, selected + forward))
        }
        for distance in 1...backward where selected >= distance { result.append(selected - distance) }
        return result
    }

}
