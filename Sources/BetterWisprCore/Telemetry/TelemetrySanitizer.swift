import Foundation

/// Keeps identifiers that leave the app to the shape of an identifier. Only the
/// leading run of letters, digits and `. - _` survives, so a value that ever
/// held a sentence, a path or a pasted block is cut at the first character
/// outside that set rather than sent. A leading `/` never survives, so a file
/// path cannot pass as a model ID.
public enum TelemetrySanitizer {
    public static let maximumIdentifierLength = 64
    static let allowed: Set<Character> = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")

    public static func identifier(_ raw: String) -> String {
        let leading = raw.prefix { allowed.contains($0) }
        let trimmed = leading.prefix(maximumIdentifierLength)
        return trimmed.isEmpty ? "unknown" : String(trimmed)
    }
}
