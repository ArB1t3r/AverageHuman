import Foundation

/// A completed suggestion may replace a captured selection, but never newer user edits.
public enum WritingRevision {
    public static func applying(_ proposal: String, to current: String, expected: String, selection: NSRange?) throws -> String {
        guard current == expected else { throw WritingError.message("Your draft changed while AI was writing. Your edits were kept; please try again.") }
        guard !proposal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WritingError.message("The model returned an empty revision. Your draft was kept.")
        }
        guard let selection else { return proposal }
        guard let range = Range(selection, in: current) else {
            throw WritingError.message("The selected text changed. Select it again before rewriting.")
        }
        return current.replacingCharacters(in: range, with: proposal)
    }
}
