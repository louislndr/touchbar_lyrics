import Foundation

/// Masks explicit words the way Apple Music's clean lyrics do: first and last letter
/// kept, the middle starred ("f**k", "b***h", "n***a"). Length is preserved, so
/// word-timing offsets stay valid.
enum Censor {
    // Roots matched anywhere inside a word ("motherfuckin'" -> "motherf**kin'").
    private static let anywhere = ["fuck", "shit", "bitch", "nigga", "nigger", "cunt"]
    // Roots matched only at the start of a word (avoids "Dickens", "passing", ...).
    private static let wordStart = ["pussy", "pussies", "dick", "whore", "asshole", "ass"]

    private static let regex: NSRegularExpression = {
        let a = anywhere.joined(separator: "|")
        let w = wordStart.sorted { $0.count > $1.count }.joined(separator: "|")
        // "ass" only as a whole word or with plural/compound suffixes, not "assume"/"class".
        return try! NSRegularExpression(
            pattern: "(?:\(a))|\\b(?:\(w))(?=es\\b|s\\b|\\b|hole)",
            options: [.caseInsensitive])
    }()

    static func clean(_ s: String) -> String {
        let ns = NSMutableString(string: s)
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let word = ns.substring(with: m.range)
            guard word.count > 2 else { continue }
            let chars = Array(word)
            let masked = String(chars.first!) + String(repeating: "*", count: chars.count - 2) + String(chars.last!)
            ns.replaceCharacters(in: m.range, with: masked)
        }
        return ns as String
    }
}
