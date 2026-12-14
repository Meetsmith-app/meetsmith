import Foundation

public enum TextDirection: Sendable { case rtl, ltr }

public enum HebrewText {
    static func isHebrew(_ scalar: Unicode.Scalar) -> Bool { (0x05D0...0x05EA).contains(scalar.value) || (0xFB1D...0xFB4F).contains(scalar.value) }
    static func isLatin(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isAlphabetic && scalar.value < 0x0250 }

    /// First strong character decides, except that a mostly Hebrew line that merely opens with an English word stays right to left.
    public static func direction(_ text: String) -> TextDirection {
        var first: TextDirection?
        var hebrew = 0, latin = 0
        for scalar in text.unicodeScalars {
            if isHebrew(scalar) { hebrew += 1; if first == nil { first = .rtl } } else if isLatin(scalar) { latin += 1; if first == nil { first = .ltr } }
        }
        if first == .ltr { return hebrew * 10 >= (hebrew + latin) * 3 ? .rtl : .ltr }
        return .rtl
    }

    /// Plain text for apps that guess direction from the first letter (WhatsApp, Mail).
    public static func markedForPaste(_ line: String) -> String {
        guard direction(line) == .rtl, let first = line.unicodeScalars.first(where: { isHebrew($0) || isLatin($0) }), isLatin(first) else { return line }
        return "\u{200F}" + line
    }

    /// Lower case, no vowel points, no gershayim inside acronyms, hyphens as spaces.
    public static func normalize(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        let scalars = Array(text.lowercased().unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            switch scalar.value {
            case 0x05BE: out.append(" ")
            case 0x0591...0x05C7, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: continue
            case 0x05F3, 0x05F4, 0x22, 0x27, 0x2019, 0x201D, 0x201C:
                let inside = index > 0 && index + 1 < scalars.count && scalars[index - 1].properties.isAlphabetic && scalars[index + 1].properties.isAlphabetic
                if !inside { out.append(" ") }
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    public static func tokens(_ text: String) -> [String] {
        normalize(text).unicodeScalars.split { !($0.properties.isAlphabetic || $0.properties.numericType != nil) }.map { String($0) }
    }

    /// One-letter words that attach to the next word, in the orders Hebrew allows.
    static let prefixes = ["ו", "ה", "ב", "כ", "ל", "מ", "ש", "וה", "וב", "וכ", "ול", "ומ", "וש", "שה", "שב", "של", "שמ", "שכ", "מה", "מש", "כש", "לכש", "בש",
                           "ושה", "ושב", "ושל", "ומה", "וכש", "כשה", "כשב", "כשל", "משה", "שבה", "שלה"]

    static func stripped(_ token: String) -> [String] {
        guard token.unicodeScalars.allSatisfy(isHebrew) else { return [] }
        return prefixes.filter { token.hasPrefix($0) && token.count - $0.count >= 3 }.map { String(token.dropFirst($0.count)) }
    }

    /// FTS5 expression for one typed word: the word, its continuation, and the word behind attached prefixes.
    static func matchGroup(_ token: String, strip: Bool = false) -> String {
        var variants = [token]
        if token.unicodeScalars.allSatisfy(isHebrew), token.count >= 2 { variants += prefixes.map { $0 + token } }
        if strip { variants += stripped(token).flatMap { base in [base] + prefixes.map { $0 + base } } }
        return "(" + variants.map { "\"\($0)\"*" }.joined(separator: " OR ") + ")"
    }

    public static func searchExpression(_ query: String) -> String? {
        let words = tokens(query)
        return words.isEmpty ? nil : words.prefix(12).map { matchGroup($0) }.joined(separator: " AND ")
    }

    /// Any meaningful word of a question may match; used to find passages for the chat.
    public static func questionExpression(_ question: String) -> String? {
        let words = Array(Set(tokens(question).filter { $0.count > 1 && !stopWords.contains($0) })).sorted()
        return words.isEmpty ? nil : words.prefix(16).map { matchGroup($0, strip: $0.count >= 4) }.joined(separator: " OR ")
    }

    public static let stopWords: Set<String> = Set("""
    של את על עם זה זו זאת הוא היא הם הן אני אתה אנחנו אתם לא כן גם רק אבל או אם כי מה מי איך איפה מתי למה כמה האם יש אין היה היתה הייתה היו יהיה להיות כל כמו יותר פחות
    אז עכשיו פה שם כאן לי לך לו לה לנו לכם להם אותו אותה אותם שלי שלך שלו שלה שלנו שלכם שלהם עוד כבר אחד אחת שני שתי בין אחרי לפני עד מול תחת בלי ליד טוב בסדר אוקיי
    נכון בעצם ממש סתם פשוט אולי צריך צריכה צריכים רוצה רוצים יכול יכולה יכולים אפשר הזה הזאת האלה אלה אלו שזה וזה בזה לזה מזה כזה ככה דבר דברים משהו מישהו הנה תודה שלום
    היום מחר אתמול שבוע חודש שנה פעם זמן אמר אמרו אמרה הוחלט דיברנו דיברו נאמר פגישה בפגישה הפגישה פגישות לגבי בנושא תגיד תגידי ספר לי היי יאללה
    the a an and or of to in on for with is are was were be it this that i you we they he she not do does did what when who how why can will would should have has had from at by as if so ok okay yes no
    just like about there here then than them our your my me us
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
