import Foundation

/// Which of two app versions is newer, decided the way Sparkle decides it, so the Updater agrees with an app's own
/// updater about what counts as an update.
///
/// A version is read as runs of digits, runs of letters, and separators, each separator on its own: "1.0b5 (1234)" is
/// 1 . 0 b 5 ␣ ( 1234 ). Full stops, spaces and punctuation are separators. The runs are compared in turn: numbers by
/// value, so 1.10 comes after 1.9, and letters alphabetically. Where one version has letters and the other a number or
/// a separator, the letters lose, which puts a beta before its release: 1.0a1 < 1.0b1 < 1.0rc1 < 1.0. When one version
/// runs out first, the longer one is newer if what it has next is a number or a separator (1.0.1 > 1.0), and older if
/// it's letters (1.0b < 1.0).
///
/// Unlike Sparkle, trailing zeros don't count: 1.0 and 1.0.0 are the same version, so an app whose feed or cask writes
/// its version with one more ".0" than the app does isn't offered the version it already has.
public enum VersionOrder {
    /// Whether `available` is newer than `installed`.
    public static func isNewer(_ available: String, than installed: String) -> Bool {
        compare(available, installed) == .orderedDescending
    }

    /// How `a` compares with `b`: `.orderedAscending` when `a` is older.
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let left = parts(of: a)
        let right = parts(of: b)
        for (one, other) in zip(left, right) {
            if one.kind == other.kind {
                switch one.kind {
                case .number:
                    let order = compareNumbers(one.text, other.text)
                    if order != .orderedSame { return order }
                case .letters:
                    if one.text != other.text { return one.text < other.text ? .orderedAscending : .orderedDescending }
                case .separator:
                    continue
                }
            } else if one.kind == .letters {
                return .orderedAscending
            } else if other.kind == .letters {
                return .orderedDescending
            } else {
                // A number against a separator: the number is the newer, as 1.0.1 is newer than 1..1.
                return one.kind == .number ? .orderedDescending : .orderedAscending
            }
        }
        guard left.count != right.count else { return .orderedSame }
        let longerIsLeft = left.count > right.count
        let rest = (longerIsLeft ? left : right).dropFirst(min(left.count, right.count))
        if rest.allSatisfy(\.isTrailingZero) { return .orderedSame }
        let longerIsNewer = rest.first?.kind != .letters
        return longerIsLeft == longerIsNewer ? .orderedDescending : .orderedAscending
    }

    struct Part: Equatable {
        enum Kind { case number, letters, separator }
        var kind: Kind
        var text: String

        /// A part that adds nothing at the end of a version: a full stop, or a number that's all zeros.
        var isTrailingZero: Bool {
            switch kind {
            case .number: text.allSatisfy { $0 == "0" }
            case .separator: text == "."
            case .letters: false
            }
        }
    }

    static func kind(of character: Character) -> Part.Kind {
        if character == "." || character.isWhitespace || character.isPunctuation { return .separator }
        if character.isASCII, character.isNumber { return .number }
        return .letters
    }

    /// The runs a version is read as. Each separator is a part of its own; digits and letters gather into runs.
    static func parts(of version: String) -> [Part] {
        var parts: [Part] = []
        for character in version {
            let kind = kind(of: character)
            if kind != .separator, let last = parts.last, last.kind == kind {
                parts[parts.count - 1].text.append(character)
            } else {
                parts.append(Part(kind: kind, text: String(character)))
            }
        }
        return parts
    }

    /// Compares two runs of digits by value, however long they are, without turning them into integers that could
    /// overflow.
    static func compareNumbers(_ a: String, _ b: String) -> ComparisonResult {
        let left = a.drop { $0 == "0" }
        let right = b.drop { $0 == "0" }
        if left.count != right.count { return left.count < right.count ? .orderedAscending : .orderedDescending }
        if left == right { return .orderedSame }
        return left < right ? .orderedAscending : .orderedDescending
    }
}
