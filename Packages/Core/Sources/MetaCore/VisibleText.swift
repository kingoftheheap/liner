import Foundation

/// How a tag value's invisible characters are shown, and typed back, in a one-line text
/// box (EDIT-01, #52). A line break showed only the first line in the Tag Panel, so an edit
/// could overwrite text the user never saw, and a text-direction mark could make a value
/// display reversed. `shown` makes each one visible; `stored` turns what was shown (or
/// typed the same way) back into the characters, so a value that isn't edited is saved
/// unchanged.
///
/// - A line break (LF, CR, CR LF, U+2028, U+2029) shows as `⏎` and is stored as LF.
/// - A tab shows as `⇥`.
/// - Other control characters show as their Control Pictures symbol (BEL as `␇`).
/// - Text-direction marks show as `⟨RLO⟩`, `⟨LRM⟩`, ... by their usual abbreviation.
///
/// A value that really contains `⏎`, `⇥` or one of these symbols is changed by an edit;
/// they don't occur in real tags.
public enum VisibleText {
    static let lineBreak: Unicode.Scalar = "\u{23CE}" // ⏎
    static let tab: Unicode.Scalar = "\u{21E5}" // ⇥
    static let open: Unicode.Scalar = "\u{27E8}" // ⟨
    static let close: Unicode.Scalar = "\u{27E9}" // ⟩

    /// The direction marks and their usual abbreviations.
    static let marks: [(scalar: UInt32, name: String)] = [
        (0x200E, "LRM"), (0x200F, "RLM"), (0x061C, "ALM"),
        (0x202A, "LRE"), (0x202B, "RLE"), (0x202C, "PDF"), (0x202D, "LRO"), (0x202E, "RLO"),
        (0x2066, "LRI"), (0x2067, "RLI"), (0x2068, "FSI"), (0x2069, "PDI"),
    ]

    /// `value` with every invisible character made visible.
    public static func shown(_ value: String) -> String {
        guard value.unicodeScalars.contains(where: needsSymbol) else { return value }
        var out = String.UnicodeScalarView()
        var previousWasCR = false
        for scalar in value.unicodeScalars {
            defer { previousWasCR = scalar == "\r" }
            switch scalar.value {
            case 0x0A where previousWasCR:
                continue // CR LF is one line break
            case 0x0A, 0x0D, 0x2028, 0x2029:
                out.append(lineBreak)
            case 0x09:
                out.append(tab)
            case 0x01 ... 0x1F:
                out.append(Unicode.Scalar(0x2400 + scalar.value) ?? scalar)
            case 0x7F:
                out.append("\u{2421}") // ␡
            default:
                if let mark = marks.first(where: { $0.scalar == scalar.value }) {
                    out.append(open)
                    out.append(contentsOf: mark.name.unicodeScalars)
                    out.append(close)
                } else {
                    out.append(scalar)
                }
            }
        }
        return String(out)
    }

    /// `text` with each symbol `shown` produces turned back into its character.
    public static func stored(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isSymbol) else { return text }
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            switch scalar.value {
            case lineBreak.value:
                out.append("\n")
            case tab.value:
                out.append("\t")
            case 0x2401 ... 0x241F:
                out.append(Unicode.Scalar(scalar.value - 0x2400) ?? scalar)
            case 0x2421:
                out.append("\u{7F}")
            case open.value:
                // "⟨RLO⟩" and the like; anything else in ⟨⟩ stays as typed.
                let rest = scalars[index...]
                if let end = rest.firstIndex(of: close), end - index <= 3,
                   let mark = marks.first(where: {
                       $0.name == String(String.UnicodeScalarView(scalars[index ..< end]))
                   }),
                   let character = Unicode.Scalar(mark.scalar)
                {
                    out.append(character)
                    index = end + 1
                } else {
                    out.append(scalar)
                }
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }

    private static func needsSymbol(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x01 ... 0x1F, 0x7F, 0x2028, 0x2029: true
        default: marks.contains { $0.scalar == scalar.value }
        }
    }

    private static func isSymbol(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case lineBreak.value, tab.value, open.value, 0x2401 ... 0x241F, 0x2421: true
        default: false
        }
    }
}
