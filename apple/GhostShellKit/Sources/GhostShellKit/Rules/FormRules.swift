import Foundation

// Ported from public/ui/ask-form-rules.js. If the page changes what a form holds or says, change it here too.

/// What the owner has put in one question of a form. `pick` holds a choice question's options and own answer, `text` a text or date answer, `value` a slider.
public struct FormAnswer: Equatable, Sendable {
    public var pick = ApprovalPick()
    public var text = ""
    public var value = 0.0

    public init(pick: ApprovalPick = ApprovalPick(), text: String = "", value: Double = 0) { (self.pick, self.text, self.value) = (pick, text, value) }
}

public enum FormRules {
    /// The longest typed answer, a text answer or an own answer to a choice.
    public static let answerMax = 500

    private static let day = Rx(#"^(\d{4})-(\d{2})-(\d{2})$"#)

    // Noon in the current time zone, so a day never slips across midnight or a clock change.
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// The date a day written YYYY-MM-DD names, or nil when it is not a real calendar day, which Feb 30 and month 13 are not.
    public static func date(_ text: String) -> Date? {
        guard let g = day.groups(text), let y = Int(g[1]), let m = Int(g[2]), let d = Int(g[3]),
              let made = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: made)
        return back.year == y && back.month == m && back.day == d ? made : nil
    }

    /// A date as the page's date input holds it: YYYY-MM-DD.
    public static func dayText(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func dayInRange(_ q: FormQuestion, _ text: String) -> Bool {
        date(text) != nil && (q.earliest.map { text >= $0 } ?? true) && (q.latest.map { text <= $0 } ?? true)
    }

    /// The range of dates a question takes, in words, or "" when it has none.
    public static func dateHint(_ q: FormQuestion) -> String {
        switch (q.earliest, q.latest) {
        case (let a?, let b?): "\(a) to \(b)"
        case (let a?, nil): "\(a) or later"
        case (nil, let b?): "\(b) or earlier"
        default: ""
        }
    }

    /// A number as the page writes it: 5, not 5.0.
    public static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    private static func decimals(_ value: Double) -> Int {
        let parts = number(value).split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 1 ? parts[1].count : 0
    }

    /// The value a slider can really rest on: a whole number of steps from its minimum, and no more than its maximum.
    public static func snap(_ q: FormQuestion, _ value: Double) -> Double {
        let steps = Swift.min(((q.max - q.min) / q.step + 1e-9).rounded(.down), Swift.max(0, ((value - q.min) / q.step).rounded(.toNearestOrAwayFromZero)))
        let scale = pow(10, Double(Swift.max(decimals(q.min), decimals(q.step))))
        return ((q.min + steps * q.step) * scale).rounded() / scale
    }

    public static func initialAnswers(_ questions: [FormQuestion]) -> [FormAnswer] {
        questions.map { FormAnswer(value: $0.type == .slider ? snap($0, $0.start) : 0) }
    }

    /// A date that is typed but out of range or not a day, which keeps the form from going.
    public static func invalid(_ q: FormQuestion, _ a: FormAnswer) -> Bool {
        q.type == .date && !a.text.isEmpty && !dayInRange(q, a.text)
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    public static func answered(_ q: FormQuestion, _ a: FormAnswer) -> Bool {
        switch q.type {
        case .choice, .choices: !a.pick.chosen.isEmpty || !trimmed(a.pick.other).isEmpty
        case .text: !trimmed(a.text).isEmpty
        case .date: dayInRange(q, a.text)
        case .slider: true
        }
    }

    public static func canSend(_ questions: [FormQuestion], _ answers: [FormAnswer]) -> Bool {
        answers.count == questions.count && zip(questions, answers).allSatisfy { q, a in !invalid(q, a) && (q.optional || answered(q, a)) }
    }

    /// The slider's value with its unit, in the message and as a screen reader says it.
    public static func valueText(_ q: FormQuestion, _ value: Double) -> String {
        q.unit.map { "\(number(value)) \($0)" } ?? number(value)
    }

    /// What a question's answer says in the message, or nil when it has none.
    private static func say(_ q: FormQuestion, _ a: FormAnswer) -> String? {
        guard answered(q, a) else { return nil }
        switch q.type {
        case .choice, .choices:
            var said = a.pick.chosen.sorted().compactMap { q.options.indices.contains($0) ? q.options[$0].label : nil }
            let own = trimmed(a.pick.other)
            if !own.isEmpty { said.append(own) }
            return said.joined(separator: ", ")
        case .text: return trimmed(a.text)
        case .date: return a.text
        case .slider: return valueText(q, a.value)
        }
    }

    /// The message that sends a form's answers to Claude as the owner's next message.
    public static func answersMessage(title: String, questions: [FormQuestion], answers: [FormAnswer]) -> String {
        let lines = questions.enumerated().map { n, q in "\(n + 1). \(q.question)\n\(say(q, answers[n]) ?? "No answer")" }
        return "Answers to the form \"\(title)\":\n\n\(lines.joined(separator: "\n\n"))"
    }

    public static func skipMessage(title: String) -> String { "Skipped the form \"\(title)\"." }
}
