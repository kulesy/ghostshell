import GhostShellKit
import Observation
import SwiftUI

// Ported from AskForm in public/ui/ask-form.js and the rules in public/ui/ask-form-rules.js. Change them together. Both apps draw it, so the Mac has it too.
// See https://github.com/kulesy/ghostshell/issues/246 for the Mac's side of the parity ledger.

/// What a chat knows of its forms: the server's record of each, the answers typed into forms not sent yet, and the sends in flight. One per open chat, kept in `ChatContext.store`.
@Observable @MainActor
final class FormStore {
    private(set) var forms: [String: FormRecord] = [:]
    private(set) var busy: Set<String> = []
    private(set) var problems: [String: String] = [:]
    /// The answers typed into forms not sent yet, kept for as long as the chat is open.
    var drafts: [String: [FormAnswer]] = [:]
    @ObservationIgnored private var loading = false
    @ObservationIgnored private let client: GhostShellClient
    @ObservationIgnored private let sessionID: String
    @ObservationIgnored private let refreshIndex: @MainActor () async -> Void

    init(client: GhostShellClient, sessionID: String, refreshIndex: @escaping @MainActor () async -> Void) { (self.client, self.sessionID, self.refreshIndex) = (client, sessionID, refreshIndex) }

    /// Reads the chat's forms. A failed read leaves what is held, and the next call shown asks again.
    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard let list = try? await client.forms(sessionID: sessionID) else { return }
        for form in list { forms[form.toolUseId] = form }
    }

    /// Sends the answers, or the note that the form was skipped, as the owner's next message, and the server settles the form with it.
    /// A refusal leaves the answers where they are. A 409 means another screen settled the form first, so the list is read again and shows how.
    func send(_ form: FormRecord, skipped: Bool, in chat: ChatContext) async {
        let id = form.toolUseId
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        problems[id] = nil
        let answers = drafts[id] ?? FormRules.initialAnswers(form.questions)
        guard skipped || FormRules.canSend(form.questions, answers) else { return }
        let text = skipped ? FormRules.skipMessage(title: form.title) : FormRules.answersMessage(title: form.title, questions: form.questions, answers: answers)
        let mine = chat.beginSending(SendingMessage(text: text))
        do {
            let reply = try await client.sendMessage(OutgoingMessage(text: text, mode: chat.status?.mode, form: OutgoingForm(id: id, skipped: skipped)), to: sessionID)
            if reply.queued { chat.endSending(mine) }
            var status = reply.status
            if let now = chat.status { (status.fast, status.remote) = (now.fast, now.remote) }
            chat.apply(status: status)
            forms[id] = reply.form ?? FormRecord(toolUseId: id, title: form.title, questions: form.questions, status: skipped ? .skipped : .answered)
            drafts[id] = nil
            chat.refresh()
            await refreshIndex()
        } catch GhostShellError.refused(let status, let message, _, _) {
            chat.endSending(mine)
            if status == 409 { await load() }
            if forms[id]?.settled != true { problems[id] = message }
        } catch {
            chat.endSending(mine)
            problems[id] = error.localizedDescription
        }
    }
}

/// A `show_form` call in the thread. It draws the card once the server's record of the form is read, and the plain tool row until then, as the page does.
struct FormItemView<Fallback: View>: View {
    @Environment(AppModel.self) private var app
    let call: ToolCall
    let chat: ChatContext
    @ViewBuilder var fallback: Fallback

    var body: some View {
        let store = chat.store(FormStore.self) { FormStore(client: chat.client, sessionID: chat.sessionID, refreshIndex: { [app] in await app.refreshIndex() }) }
        Group {
            if let form = store.forms[call.id] { FormCard(form: form, store: store, chat: chat) } else { fallback }
        }
        .task(id: call.status) { if store.forms[call.id]?.settled != true { await store.load() } }
    }
}

private struct FormCard: View {
    let form: FormRecord
    let store: FormStore
    let chat: ChatContext

    var body: some View {
        let id = form.toolUseId
        let busy = store.busy.contains(id)
        let answers = store.drafts[id] ?? FormRules.initialAnswers(form.questions)
        VStack(alignment: .leading, spacing: 0) {
            Text("Form from Claude").font(ChatStyle.small).fontWeight(.medium).foregroundStyle(ChatStyle.muted)
            Text(verbatim: form.title).font(ChatStyle.body).fontWeight(.semibold).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
            if form.settled {
                Text(form.status == .skipped ? "Skipped" : "Answered").font(ChatStyle.body).foregroundStyle(ChatStyle.muted).padding(.top, 12)
                    .accessibilityIdentifier("form-settled")
            } else {
                ForEach(Array(form.questions.enumerated()), id: \.offset) { n, question in
                    FormQuestionView(question: question, answer: answerBinding(n), busy: busy).padding(.top, 16)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actions(answers, busy); if busy { Spinner() } }
                    VStack(alignment: .leading, spacing: 8) { actions(answers, busy) }
                }
                .padding(.top, 16)
                if let problem = store.problems[id] {
                    Text(verbatim: "Not sent: \(problem)").font(ChatStyle.small).foregroundStyle(ChatStyle.removed).padding(.top, 8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(ChatStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatStyle.card, in: GhostCorner(ChatStyle.radiusCard))
        .overlay(GhostCorner(ChatStyle.radiusCard).strokeBorder(ChatStyle.border))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("form-card")
    }

    @ViewBuilder private func actions(_ answers: [FormAnswer], _ busy: Bool) -> some View {
        Button("Send answers") { Task { await store.send(form, skipped: false, in: chat) } }
            .buttonStyle(.ghost(.primary, fills: GhostMetrics.current.touch))
            .disabled(busy || !FormRules.canSend(form.questions, answers))
            .accessibilityIdentifier("form-send")
        Button("Skip") { Task { await store.send(form, skipped: true, in: chat) } }
            .buttonStyle(.ghost(.outline, fills: GhostMetrics.current.touch))
            .disabled(busy)
            .accessibilityIdentifier("form-skip")
    }

    /// Reads the answer, and sizes the answers to the questions on the first write.
    private func answerBinding(_ n: Int) -> Binding<FormAnswer> {
        let id = form.toolUseId
        return Binding(
            get: { (store.drafts[id] ?? FormRules.initialAnswers(form.questions))[n] },
            set: { fresh in
                var all = store.drafts[id] ?? FormRules.initialAnswers(form.questions)
                all[n] = fresh
                store.drafts[id] = all
            })
    }
}

private struct FormQuestionView: View {
    let question: FormQuestion
    @Binding var answer: FormAnswer
    let busy: Bool

    /// The question with the page's quiet tags after it.
    private var legend: AttributedString {
        var text = AttributedString(question.question)
        for tag in [question.type == .choices ? "pick any" : nil, question.optional ? "optional" : nil].compactMap({ $0 }) {
            var quiet = AttributedString(" (\(tag))")
            quiet.foregroundColor = Color.ghost.mutedForeground
            text += quiet
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.questionGap) {
            Text(legend).font(ChatStyle.questionFont).fixedSize(horizontal: false, vertical: true)
            switch question.type {
            case .text: textField
            case .date: FormDateField(question: question, text: $answer.text).disabled(busy)
            case .slider: slider
            case .choice, .choices: choices
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var textField: some View {
        TextField(question.placeholder ?? "", text: Binding(get: { answer.text }, set: { answer.text = String($0.prefix(FormRules.answerMax)) }), prompt: ChatStyle.fieldPrompt(question.placeholder ?? ""))
            .modifier(AnswerField())
            .disabled(busy)
            .accessibilityLabel(question.question)
    }

    private var slider: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: FormRules.valueText(question, answer.value)).font(ChatStyle.body).fontWeight(.semibold).monospacedDigit()
            Slider(value: Binding(get: { answer.value }, set: { answer.value = FormRules.snap(question, $0) }), in: question.min...question.max, step: question.step)
                .tint(Color.ghost.primary)
                .disabled(busy)
                .accessibilityLabel(question.question)
                .accessibilityValue(FormRules.valueText(question, answer.value))
            HStack {
                Text(verbatim: FormRules.valueText(question, question.min))
                Spacer(minLength: 12)
                Text(verbatim: FormRules.valueText(question, question.max))
            }
            .font(ChatStyle.small).monospacedDigit().foregroundStyle(ChatStyle.muted)
        }
    }

    private var choices: some View {
        let multi = question.type == .choices
        return VStack(alignment: .leading, spacing: ChatStyle.questionGap) {
            ForEach(Array(question.options.enumerated()), id: \.offset) { n, option in
                OptionButton(label: option.label, description: option.description, chosen: answer.pick.chosen.contains(n), busy: busy) { answer.pick.choose(n, multiSelect: multi) }
                    .accessibilityHint(Text(verbatim: question.question))
            }
            TextField("Or write your own answer", text: Binding(get: { answer.pick.other }, set: { answer.pick.type(String($0.prefix(FormRules.answerMax)), multiSelect: multi) }), prompt: ChatStyle.fieldPrompt("Or write your own answer"))
                .modifier(AnswerField())
                .disabled(busy)
                .accessibilityLabel("Your own answer")
        }
    }
}

/// A date question. It starts empty like the page's date input, and the first tap fills today, held inside the question's range.
private struct FormDateField: View {
    let question: FormQuestion
    @Binding var text: String

    // 1900 and 2200, which bound a question with no range of its own.
    private static let earliest = Date(timeIntervalSince1970: -2_208_988_800)
    private static let latest = Date(timeIntervalSince1970: 7_258_118_400)

    var body: some View {
        let lower = question.earliest.flatMap(FormRules.date) ?? Self.earliest
        let upper = question.latest.flatMap(FormRules.date) ?? Self.latest
        let hint = FormRules.dateHint(question)
        let invalid = !text.isEmpty && !FormRules.dayInRange(question, text)
        VStack(alignment: .leading, spacing: 4) {
            if let picked = FormRules.date(text) {
                HStack(spacing: 12) {
                    DatePicker(question.question, selection: Binding(get: { picked }, set: { text = FormRules.dayText($0) }), in: lower...upper, displayedComponents: .date)
                        .labelsHidden()
                    if question.optional { Button("Clear") { text = "" }.buttonStyle(.borderless) }
                    Spacer(minLength: 0)
                }
            } else {
                Button { text = FormRules.dayText(Swift.min(Swift.max(Date(), lower), upper)) } label: {
                    Text("Choose a date").foregroundStyle(ChatStyle.muted).frame(maxWidth: .infinity, alignment: .leading).modifier(AnswerField())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(question.question)
                .accessibilityHint("Chooses today's date")
            }
            if !hint.isEmpty {
                Text(verbatim: invalid ? "Pick a date from \(hint)" : hint).font(ChatStyle.small).foregroundStyle(invalid ? AnyShapeStyle(ChatStyle.removed) : AnyShapeStyle(ChatStyle.muted))
            }
        }
    }
}
