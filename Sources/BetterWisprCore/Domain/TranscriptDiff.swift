import Foundation

/// Word-level changes between what was transcribed and the cleaned-up text, for showing what cleanup did.
/// Words match ignoring case and punctuation, so a capital or comma added by cleanup is not a change.
public enum TranscriptDiff {
    public enum Change: Equatable, Sendable {
        /// A word kept from the original, as it was transcribed.
        case same(String)
        case removed(String)
        case added(String)
    }

    /// Changes from `original` to `text`, or nil when the differing middle is too long to compare quickly.
    public static func changes(from original: String, to text: String, limit: Int = 1_000_000) -> [Change]? {
        let old = original.split(whereSeparator: \.isWhitespace).map(String.init)
        let new = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let oldKeys = old.map(key), newKeys = new.map(key)
        var prefix = 0
        while prefix < old.count, prefix < new.count, oldKeys[prefix] == newKeys[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              oldKeys[old.count - 1 - suffix] == newKeys[new.count - 1 - suffix] { suffix += 1 }
        let a = oldKeys[prefix..<(old.count - suffix)], b = newKeys[prefix..<(new.count - suffix)]
        let n = a.count, m = b.count
        guard n * m <= limit else { return nil }
        // lengths[i * (m + 1) + j] is the longest common run of a[i...] and b[j...].
        var lengths = [Int](repeating: 0, count: (n + 1) * (m + 1))
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lengths[i * (m + 1) + j] = a[prefix + i] == b[prefix + j]
                    ? lengths[(i + 1) * (m + 1) + j + 1] + 1
                    : max(lengths[(i + 1) * (m + 1) + j], lengths[i * (m + 1) + j + 1])
            }
        }
        var changes = old[..<prefix].map(Change.same)
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[prefix + i] == b[prefix + j] {
                changes.append(.same(old[prefix + i]))
                i += 1
                j += 1
            } else if i < n, j == m || lengths[(i + 1) * (m + 1) + j] >= lengths[i * (m + 1) + j + 1] {
                changes.append(.removed(old[prefix + i]))
                i += 1
            } else {
                changes.append(.added(new[prefix + j]))
                j += 1
            }
        }
        changes += old[(old.count - suffix)...].map(Change.same)
        return changes
    }

    private static func key(_ word: String) -> String {
        String(word.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
