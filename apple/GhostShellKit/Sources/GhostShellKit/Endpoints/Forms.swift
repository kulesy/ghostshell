import Foundation

// NOTE: [3 Dec 2026] EK - These types mirror what `readForm` in lib/forms.mjs stores and the `forms` route of server.mjs sends, and the rules in Rules/FormRules.swift mirror
// public/ui/ask-form-rules.js. Nothing there names this file, so check both when either moves.

/// One option of a choice question.
public struct FormOption: Hashable, Sendable, Decodable {
    public var label: String
    public var description: String?

    private enum Key: String, CodingKey { case label, description }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        label = try c.decode(String.self, forKey: .label)
        description = c.value(.description)
    }
    public init(label: String, description: String? = nil) { (self.label, self.description) = (label, description) }
}

/// One question of a form Claude showed. A type this app does not know leaves the record unreadable, and the call then draws as a plain tool row.
public struct FormQuestion: Hashable, Sendable, Decodable {
    public enum Kind: String, Hashable, Sendable, Decodable { case choice, choices, text, date, slider }

    public var type: Kind
    public var question: String
    public var optional: Bool
    public var options: [FormOption]
    public var placeholder: String?
    /// A date question's first and last day, written YYYY-MM-DD.
    public var earliest: String?
    public var latest: String?
    /// A slider's range, step, starting value and unit.
    public var min: Double
    public var max: Double
    public var step: Double
    public var start: Double
    public var unit: String?

    private enum Key: String, CodingKey { case type, question, optional, options, placeholder, min, max, step, start, unit }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        type = try c.decode(Kind.self, forKey: .type)
        question = try c.decode(String.self, forKey: .question)
        optional = c.value(.optional) ?? false
        options = c.list(.options)
        placeholder = c.value(.placeholder)
        // The server writes min and max as days for a date and as numbers for a slider.
        let day = type == .date, slider = type == .slider
        earliest = day ? (c.value(.min) as String?) : nil
        latest = day ? (c.value(.max) as String?) : nil
        min = slider ? ((c.value(.min) as Double?) ?? 0) : 0
        max = slider ? ((c.value(.max) as Double?) ?? 1) : 1
        step = slider ? ((c.value(.step) as Double?) ?? 1) : 1
        start = slider ? ((c.value(.start) as Double?) ?? min) : min
        unit = c.value(.unit)
    }
    public init(type: Kind, question: String, optional: Bool = false, options: [FormOption] = [], placeholder: String? = nil, earliest: String? = nil, latest: String? = nil,
                min: Double = 0, max: Double = 1, step: Double = 1, start: Double? = nil, unit: String? = nil) {
        (self.type, self.question, self.optional, self.options, self.placeholder) = (type, question, optional, options, placeholder)
        (self.earliest, self.latest, self.min, self.max, self.step, self.start, self.unit) = (earliest, latest, min, max, step, start ?? min, unit)
    }
}

public enum FormStatus: Hashable, Sendable, ServerWord {
    case open, answered, skipped
    case other(String)
    public init(word: String) {
        self = switch word { case "open": .open; case "answered": .answered; case "skipped": .skipped; default: .other(word) }
    }
}

/// A form Claude showed with `show_form`, as the server stored it. The chat draws the card from this and never from the call's input.
public struct FormRecord: Hashable, Sendable, Decodable {
    public var toolUseId: String
    public var title: String
    public var questions: [FormQuestion]
    public var status: FormStatus

    /// Answered or skipped, so the card says which and takes no more answers.
    public var settled: Bool { status == .answered || status == .skipped }

    private enum Key: String, CodingKey { case toolUseId, title, questions, status }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        toolUseId = try c.decode(String.self, forKey: .toolUseId)
        title = c.value(.title) ?? ""
        questions = try c.decode([FormQuestion].self, forKey: .questions)
        status = c.value(.status) ?? .open
    }
    public init(toolUseId: String, title: String, questions: [FormQuestion], status: FormStatus = .open) {
        (self.toolUseId, self.title, self.questions, self.status) = (toolUseId, title, questions, status)
    }
}

private struct FormsReply: Decodable, Sendable {
    var forms: [FormRecord]
    private enum Key: String, CodingKey { case forms }
    init(from decoder: Decoder) throws { forms = try decoder.container(keyedBy: Key.self).list(.forms) }
}

extension GhostShellClient {
    /// The forms Claude showed in a chat, which the thread draws its `show_form` calls from.
    public func forms(sessionID: String) async throws -> [FormRecord] {
        let reply: FormsReply = try await get("api/sessions/\(try pathID(sessionID))/forms")
        return reply.forms
    }
}
