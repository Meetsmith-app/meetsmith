import Foundation

/// The templates and recipes that ship with Meetsmith. All wording is our own.
public enum Library {
    private static func template(_ id: String, _ name: String, _ context: String, _ sections: [(String, String)]) -> Template {
        var value = Template(id: "builtin.\(id)", name: name, context: context, sections: sections.map { Template.Section(heading: $0.0, guidance: $0.1) }, isBuiltin: true)
        for index in value.sections.indices { value.sections[index].id = "\(id).\(index)" }
        return value
    }

    public static var templates: [Template] { [
        template("general", tr("By topic", "לפי נושאים"), tr("A general meeting. Split the summary by the topics that actually came up, in the order they came up, and give each topic its own heading.", "פגישה כללית. חלק את הסיכום לפי הנושאים שעלו בפועל, בסדר שבו עלו, ותן לכל נושא כותרת משלו."), []),
        template("decisions", tr("Decisions and team", "החלטות וצוות"), tr("A regular team meeting. The reader wasn't there and wants to know what changed and what's stuck.", "ישיבת צוות שוטפת. הקורא לא היה בישיבה ורוצה לדעת מה השתנה ומה תקוע."), [
            (tr("What was decided", "מה הוחלט"), tr("Each decision on its own line, with the reason given for it.", "כל החלטה בשורה, עם הסיבה שניתנה לה.")), (tr("Where everything stands", "איפה כל דבר עומד"), tr("Progress by person or topic.", "התקדמות לפי אדם או נושא.")),
            (tr("What's blocking", "מה חוסם"), tr("Delays, dependencies and who can unblock them.", "עיכובים, תלויות ומי יכול לשחרר אותם.")), (tr("Still open", "נשאר פתוח"), tr("Questions that weren't closed and when they'll be revisited.", "שאלות שלא נסגרו ומתי חוזרים אליהן."))]),
        template("client", tr("Customer call", "שיחה עם לקוח"), tr("A call with a customer or supplier. The reader needs to remember what matters to the other side and what was promised.", "שיחה עם לקוח או ספק. הקורא צריך לזכור מה חשוב לצד השני ומה הובטח לו."), [
            (tr("Where the customer stands", "המצב אצל הלקוח"), tr("What's going on for them now and what they're trying to achieve.", "מה קורה אצלו עכשיו ומה הוא מנסה להשיג.")), (tr("What matters to them", "מה חשוב לו"), tr("Needs, concerns and objections, in their own words where possible.", "צרכים, חששות והתנגדויות, במילים שלו ככל האפשר.")),
            (tr("Money and timelines", "כסף ולוחות זמנים"), tr("Prices, budget and dates that were said explicitly.", "מחירים, תקציב ותאריכים שנאמרו במפורש.")), (tr("What we promised", "מה הבטחנו"), tr("Our commitments, and what they committed to do.", "התחייבויות שלנו, ומה הוא התחייב לעשות."))]),
        template("oneonone", tr("One-on-one", "שיחה אישית"), tr("A conversation between two people who work together. Write gently and without judging.", "שיחה בין שני אנשים שעובדים יחד. כתוב בעדינות ובלי לשפוט."), [
            (tr("How they're doing", "מה שלומו"), tr("Workload, mood and what comes up about work.", "עומס, מצב רוח ומה שעולה לגבי העבודה.")), (tr("Wins and struggles", "הישגים וקשיים"), tr("What went well and what was hard since the last conversation.", "מה הצליח ומה היה קשה מאז השיחה הקודמת.")),
            (tr("Feedback", "משוב"), tr("Feedback given in either direction, with the example given.", "משוב שניתן בכל כיוון, עם הדוגמה שניתנה.")), (tr("Agreements", "הסכמות"), tr("What was agreed for next time.", "מה סוכם להמשך."))]),
        template("interview", tr("Interview", "ריאיון"), tr("A job interview, research interview or user interview. Separate what was said from impressions.", "ריאיון עבודה, תחקיר או שיחת מחקר. הפרד בין מה שנאמר לבין התרשמות."), [
            (tr("Background", "רקע"), tr("Who the interviewee is and their experience.", "מי המרואיין ומה הניסיון שלו.")), (tr("Main answers", "תשובות עיקריות"), tr("Each key question and its answer.", "כל שאלה מרכזית והתשובה עליה.")),
            (tr("Examples and stories", "דוגמאות וסיפורים"), tr("Concrete cases the interviewee described.", "מקרים קונקרטיים שהמרואיין תיאר.")), (tr("What to find out next", "מה עוד לברר"), tr("Topics that didn't get a full answer.", "נושאים שלא קיבלו תשובה מלאה."))]),
    ] }

    private static func recipe(_ id: String, _ name: String, _ details: String, _ phase: Recipe.Phase, _ prompt: String) -> Recipe {
        Recipe(id: "builtin.\(id)", name: name, details: details, prompt: prompt, phase: phase, isBuiltin: true)
    }

    public static var recipes: [Recipe] { [
        recipe("catchup", tr("What did I miss", "מה פספסתי"), tr("A quick catch-up for someone who joined late", "עדכון קצר למי שנכנס באמצע"), .during, tr("Summarize what's been said so far in three to five lines. Start with what's being discussed right now, then decisions, then questions waiting for my answer.", "סכם בשלוש עד חמש שורות את מה שנאמר עד עכשיו. התחל במה שנדון ברגע זה, ואז החלטות, ואז שאלות שמחכות לתשובה שלי.")),
        recipe("sofar", tr("Tasks so far", "המשימות עד כאן"), tr("Who took on what, as of now", "מי לקח על עצמו מה, נכון לעכשיו"), .during, tr("List every task someone took on so far. On each line: what, who and when. Mark tasks without an owner.", "רשום את כל המשימות שמישהו קיבל על עצמו עד עכשיו. בכל שורה: מה, מי ומתי. סמן משימות שאין להן אחראי.")),
        recipe("prep", tr("Prep for a call", "הכנה לשיחה"), tr("What to remember and ask before the meeting", "מה כדאי לזכור ולשאול לפני הפגישה"), .before, tr("Prepare me for the next meeting with these people. What we agreed last time, what's still open, and three questions worth asking.", "הכן אותי לפגישה הבאה עם האנשים האלה. מה סיכמנו בפעם הקודמת, מה עוד פתוח, ושלוש שאלות שכדאי לשאול.")),
        recipe("promises", tr("What I promised", "מה הבטחתי"), tr("My commitments to others", "ההתחייבויות שלי לאחרים"), .between, tr("Find everything I promised to do. Group by person, and say when I promised and whether a due date was mentioned.", "מצא את כל מה שאני הבטחתי לעשות. קבץ לפי אדם, וציין מתי הבטחתי ואם הוזכר תאריך יעד.")),
        recipe("thread", tr("Timeline of a topic", "ציר הזמן של נושא"), tr("How one thing evolved from meeting to meeting", "איך דבר אחד התפתח מפגישה לפגישה"), .between, tr("Describe how the main topics evolved from meeting to meeting, in time order. Note decisions that changed along the way.", "תאר איך הנושאים המרכזיים התפתחו מפגישה לפגישה, לפי סדר הזמן. ציין החלטות שהשתנו בדרך.")),
        recipe("message", tr("Message for those who missed it", "הודעה למי שלא היה"), tr("A short update to send", "עדכון קצר לשליחה"), .after, tr("Write a short message for someone who wasn't in the meeting: what was decided, what's expected and what's needed from them. No long opening.", "כתוב הודעה קצרה למי שלא היה בפגישה: מה הוחלט, מה צפוי ומה נדרש ממנו. בלי פתיח ארוך.")),
        recipe("doubts", tr("Weak spots", "נקודות חלשות"), tr("What's unclear or contradictory", "מה לא ברור או סותר"), .after, tr("Go over what was said and find contradictions, untested assumptions and decisions without an owner. Write only what rests on what was actually said.", "עבור על מה שנאמר ומצא סתירות, הנחות שלא נבדקו והחלטות בלי אחראי. כתוב רק מה שנשען על הדברים עצמם.")),
        recipe("quotes", tr("In their words", "במילים שלהם"), tr("Quotes worth keeping", "ציטוטים שכדאי לשמור"), .after, tr("Pick up to eight important sentences that were said, word for word. For each one, say who said it and why it matters.", "בחר עד שמונה משפטים חשובים שנאמרו, כלשונם. לכל משפט ציין מי אמר ולמה הוא חשוב.")),
    ] }

    /// Recipes worth offering for a scope at this moment.
    public static func suggested(_ recipes: [Recipe], scope: ChatScope, isRecording: Bool) -> [Recipe] {
        let phases: [Recipe.Phase] = switch scope { case .note: isRecording ? [.during] : [.after]; case .person, .company: [.before, .between]; default: [.between, .before] }
        return Array(recipes.filter { phases.contains($0.phase) }.prefix(4))
    }
}
