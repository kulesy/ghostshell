import GhostShellKit
import SwiftUI

// Every string a card shows came from the server or the model, so it goes through `Text(verbatim:)` and never as Markdown.
// No button here takes a keyboard shortcut or the default action, so Return in the composer can never approve anything.

extension EnvironmentValues {
    /// How tall a card's body may grow before it scrolls, so the card's buttons stay in the prompt stack's view. The default caps nothing.
    @Entry var approvalBodyCap: CGFloat = 10_000
}

/// The frame all three cards share: a waiting lamp, a title, the body and the buttons. The body takes the height it needs and scrolls only when the dock is short.
private struct CardFrame<Content: View, Actions: View>: View {
    let title: String
    let prompt: PendingApproval
    let state: ApprovalCardState
    /// A card with notes, such as a nest's consequences, lays its body out in full and lets the stack scroll, so Allow cannot be pressed with a line cut off above it.
    var uncapped = false
    /// The body starts with a path line, which the page pulls up under the title. The whole body moves, because its scroll would clip the line's top.
    var startsWithPath = false
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    @Environment(\.approvalBodyCap) private var bodyCap

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.cardGap) {
            HStack(alignment: ChatStyle.titleAlignment, spacing: 8) {
                ChatLamp(state: "waiting").padding(.top, ChatStyle.cardLamp).accessibilityHidden(true)
                Text(verbatim: title).font(ChatStyle.body).fontWeight(.semibold).foregroundStyle(ChatStyle.warningText).noticeLine()
                    .frame(minHeight: ChatStyle.titleHeight).textSelection(.enabled)
            }
            Group {
                if uncapped {
                    lines
                } else {
                    ScrollViewReader { proxy in
                        HuggingScroll(maxHeight: bodyCap, fades: .vertical) { lines }
                            .onChange(of: state.inputOpen) { _, open in
                                // The well joins the layout in this update, so the scroll waits one turn to land on it.
                                if open { Task { @MainActor in withAnimation { proxy.scrollTo(AllInput.scrollID, anchor: .top) } } }
                            }
                    }
                }
            }
            .padding(.top, startsWithPath ? ChatStyle.pathMargin.top : 0)
            FarNotes(prompt: prompt)
            // The page's `.approval-actions` is a wrapping flex row. On a phone the buttons of a line share its width.
            FlowLayout(spacing: 8, fills: GhostMetrics.current.touch) {
                actions
                if state.busy { Spinner().flowKeepsSize() }
            }
            // A linked computer's card stays up while its answer travels.
            .disabled(state.busy || prompt.answering)
            .padding(.top, ChatStyle.actionsMargin)
        }
        .padding(ChatStyle.cardPadding)
        .chatText()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatStyle.card, in: GhostCorner(ChatStyle.radiusCard))
        .overlay(GhostCorner(ChatStyle.radiusCard).strokeBorder(ChatStyle.approvalEdge))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: title))
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: ChatStyle.cardGap) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What stands between the owner and an answer to a linked computer's card. Every other card draws nothing here.
private struct FarNotes: View {
    let prompt: PendingApproval

    var body: some View {
        let lines = LinkedRules.farNotes(prompt).joined(separator: " ")
        let link = LinkedRules.farLink(prompt)
        if !lines.isEmpty || link != nil {
            Text(sentence(lines, link)).font(ChatStyle.body).noticeLine().tint(Color.ghost.primary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    /// The page's link runs on after the sentence.
    private func sentence(_ lines: String, _ link: URL?) -> AttributedString {
        guard let link else { return AttributedString(lines) }
        var more = AttributedString("Open on claude.ai")
        more.link = link
        more.swiftUI.underlineStyle = .single
        return AttributedString(lines.isEmpty ? "" : "\(lines) ") + more
    }
}

private struct LabelledText: View {
    let label: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.labelGap) {
            Text(verbatim: label).font(ChatStyle.small).fontWeight(ChatStyle.labelWeight).foregroundStyle(ChatStyle.muted)
            ToolIO(text: text, maxHeight: ChatStyle.wellHeight, command: true)
        }
    }
}

/// The lines before and after, as the page draws them: `-` lines tinted red and `+` lines green.
private struct DiffBlock: View {
    let diff: ApprovalParts.Diff

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.removed.enumerated()), id: \.offset) { _, line in row("- ", line, ChatStyle.removed) }
                ForEach(Array(diff.added.enumerated()), id: \.offset) { _, line in row("+ ", line, ChatStyle.added) }
            }
            .padding(.vertical, ChatStyle.diffInset)
            .textSelection(.enabled)
        }
        .frame(maxHeight: ChatStyle.wellHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(ChatStyle.well, in: GhostCorner(ChatStyle.radiusInner))
        .clipShape(GhostCorner(ChatStyle.radiusInner))
    }

    /// The page colours the diff's text.
    private func row(_ sign: String, _ line: String, _ tint: Color) -> some View {
        Text(verbatim: sign + line).font(ChatStyle.mono).cssLine(ChatStyle.monoFace, ChatStyle.commandLine)
            .foregroundStyle(tint)
            .padding(.horizontal, ChatStyle.diffRowPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AllInput: View {
    static let scrollID = "all-input"
    let prompt: PendingApproval
    @Bindable var state: ApprovalCardState

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.inputGap) {
            Button { state.inputOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 10 * GhostMetrics.current.scale, weight: .semibold)).rotationEffect(.degrees(state.inputOpen ? 90 : 0)).frame(width: 12)
                    Text("All input").font(ChatStyle.body)
                }
                .frame(minHeight: ChatStyle.titleHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(state.inputOpen ? "expanded" : "collapsed")
            if state.inputOpen { ToolIO(text: Approvals.allInput(of: prompt), maxHeight: ChatStyle.openWellHeight, command: true) }
        }
        .foregroundStyle(ChatStyle.muted)
        .id(Self.scrollID)
    }
}

private extension View {
    /// The page's buttons share the card's width on a phone and keep their own width on a pointer.
    func decisionButton(primary: Bool = false) -> some View {
        buttonStyle(.ghost(primary ? .primary : .outline, fills: GhostMetrics.current.touch))
    }
}

struct PermissionCard: View {
    let prompt: PendingApproval
    let chat: ChatContext
    let model: ApprovalsModel
    let state: ApprovalCardState

    var body: some View {
        let parts = Approvals.parts(of: prompt, connectors: chat.session.connectors, place: Approvals.place(groupKind: chat.groupKind))
        let id = prompt.requestID
        CardFrame(title: parts.title, prompt: prompt, state: state, uncapped: !parts.notes.isEmpty, startsWithPath: parts.path?.isEmpty == false) {
            if let path = parts.path, !path.isEmpty {
                Text(verbatim: Approvals.breakable(path)).font(ChatStyle.monoSmall).foregroundStyle(ChatStyle.muted).cssLine(ChatStyle.monoSmallFace, ChatStyle.captionLine)
                    .accessibilityLabel(Text(verbatim: path)).padding(.leading, ChatStyle.pathMargin.leading)
            }
            if !parts.notes.isEmpty {
                // The page's 0.25rem between notes.
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(parts.notes.enumerated()), id: \.offset) { _, note in
                        Text(verbatim: note).font(ChatStyle.body).noticeLine().fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                .padding(ChatStyle.pathMargin)
            }
            ForEach(Array(parts.fields.filter { !$0.value.isEmpty }.enumerated()), id: \.offset) { _, field in
                LabelledText(label: field.label, text: field.value)
            }
            if let diff = parts.diff { DiffBlock(diff: diff) }
            if let description = prompt.description, !description.isEmpty {
                Text(verbatim: description).font(ChatStyle.body).noticeLine().foregroundStyle(ChatStyle.muted).textSelection(.enabled)
            }
            AllInput(prompt: prompt, state: state)
        } actions: {
            if !prompt.cut {
                Button("Allow") { model.decide(.allow, requestID: id, in: chat) }
                    .decisionButton(primary: true).accessibilityHint(Text(verbatim: parts.title))
            }
            if prompt.always {
                Button("Always allow") { model.decide(.always, requestID: id, in: chat) }
                    .decisionButton().accessibilityHint(Text(verbatim: parts.title))
            }
            Button("Deny") { model.decide(.deny, requestID: id, in: chat) }
                .decisionButton().accessibilityHint(Text(verbatim: parts.title))
        }
    }
}

struct QuestionCard: View {
    let prompt: PendingApproval
    let chat: ChatContext
    let model: ApprovalsModel
    @Bindable var state: ApprovalCardState
    @Environment(\.windowHeight) private var windowHeight
    @Environment(\.approvalBodyCap) private var bodyCap

    var body: some View {
        let questions = Approvals.questions(of: prompt)
        let id = prompt.requestID
        let answers = Approvals.answers(for: questions, picks: picks(questions.count))
        // Its own scroll below takes the cap, so the frame adds none.
        CardFrame(title: "Claude is asking", prompt: prompt, state: state, uncapped: true) {
            // The page's `.ask-body`: it scrolls inside min(45% of the window, 28rem) and fades at an edge that has more.
            HuggingScroll(maxHeight: min(Approvals.askBodyMax(windowHeight: windowHeight, rem: GhostMetrics.current.rem), bodyCap), fades: .vertical) {
                VStack(alignment: .leading, spacing: ChatStyle.askGap) {
                    ForEach(Array(questions.enumerated()), id: \.offset) { n, question in
                        QuestionBlock(question: question, pick: pickBinding(n, questions.count), busy: state.busy || prompt.answering || prompt.cut)
                    }
                }
            }
            .padding(.top, ChatStyle.askMargin)
        } actions: {
            if !prompt.cut {
                Button("Send answers") { model.decide(.answer(answers), requestID: id, in: chat) }
                    .decisionButton(primary: true).disabled(!Approvals.isComplete(questions, answers: answers))
            }
            Button("Skip") { model.decide(.deny, requestID: id, in: chat) }.decisionButton()
        }
    }

    private func picks(_ count: Int) -> [ApprovalPick] {
        state.picks.count == count ? state.picks : Array(repeating: ApprovalPick(), count: count)
    }

    /// Reads the picks, and sizes them to the question count on the first write.
    private func pickBinding(_ n: Int, _ count: Int) -> Binding<ApprovalPick> {
        Binding(
            get: { picks(count)[n] },
            set: { fresh in
                if state.picks.count != count { state.picks = Array(repeating: ApprovalPick(), count: count) }
                state.picks[n] = fresh
            })
    }
}

private struct QuestionBlock: View {
    let question: ApprovalQuestion
    @Binding var pick: ApprovalPick
    let busy: Bool
    private static let k = GhostMetrics.current.scale

    private static func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.questionGap) {
            // The page's legend runs inline, so a long question wraps back under the chip to the card's left edge.
            InlineFlow(space: 3.3 * Self.k) {
                if let header = question.header {
                    Text(verbatim: header).font(ChatStyle.chipFont).fontWeight(.medium).foregroundStyle(ChatStyle.chipInk)
                        .padding(ChatStyle.chipPadding)
                        .background(ChatStyle.chip, in: Capsule())
                        // The page's `vertical-align: 0.1em`.
                        .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 1.2 * Self.k }
                        .inlineGap(8 * Self.k)
                }
                ForEach(Array(Self.words(question.question).enumerated()), id: \.offset) { _, word in
                    Text(verbatim: word).font(ChatStyle.questionFont).ghostLeading(14 * Self.k)
                }
                if question.multiSelect {
                    ForEach(["(pick", "any)"], id: \.self) { word in Text(verbatim: word).font(ChatStyle.questionFont).foregroundStyle(ChatStyle.muted).ghostLeading(14 * Self.k) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [question.header, question.question, question.multiSelect ? "(pick any)" : nil].compactMap { $0 }.joined(separator: " ")))
            ForEach(Array(question.options.enumerated()), id: \.offset) { n, option in
                let chosen = pick.chosen.contains(n)
                OptionButton(label: option.label, description: option.description, chosen: chosen, busy: busy) { pick.choose(n, multiSelect: question.multiSelect) }
                    .accessibilityHint(Text(verbatim: question.question))
                if chosen, let preview = option.preview {
                    // The page's `.approval pre` sets the preview like a command, 0.5rem under the options' own gap.
                    ToolIO(text: preview, maxHeight: ChatStyle.wellHeight, command: true).padding(.top, ChatStyle.cardGap)
                }
            }
            TextField("Or write your own answer", text: Binding(
                get: { pick.other },
                set: { pick.type($0, multiSelect: question.multiSelect) }), prompt: ChatStyle.fieldPrompt("Or write your own answer"))
                .modifier(AnswerField())
                .disabled(busy)
                .accessibilityLabel("Your own answer")
        }
    }
}

/// The "Or write your own answer" field, outlined in the input colour at the height the page gives it.
struct AnswerField: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(ChatStyle.fieldFont)
            .fieldSurface(Color.ghost.card, tint: Color.ghost.input.opacity(scheme == .dark ? 0.3 : 0))
            .padding(.horizontal, 12)
            .frame(minHeight: ChatStyle.fieldHeight)
            // The page fills its inputs in dark only.
            .background(Color.ghost.input.opacity(scheme == .dark ? 0.3 : 0), in: GhostCorner(ChatStyle.radiusButton))
            .overlay(GhostCorner(ChatStyle.radiusButton).strokeBorder(ChatStyle.fieldEdge))
    }
}

struct OptionButton: View {
    let label: String
    let description: String?
    let chosen: Bool
    let busy: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    private static let k = GhostMetrics.current.scale
    /// The page's 20px line over its 14px text.
    private static let lineHeight: CGFloat = 20 / 14

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2 * Self.k) {
                    Text(verbatim: label).font(ChatStyle.body).fontWeight(.medium).ghostLeading(14 * Self.k, Self.lineHeight)
                    if let description {
                        Text(verbatim: description).font(ChatStyle.optionDescription).foregroundStyle(ChatStyle.muted).multilineTextAlignment(.leading).ghostLeading(14 * Self.k, Self.lineHeight)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(ChatStyle.optionPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(chosen ? ChatStyle.selectedFill(scheme) : ChatStyle.optionFill, in: GhostCorner(ChatStyle.radiusInner))
            .overlay(GhostCorner(ChatStyle.radiusInner).strokeBorder(chosen ? ChatStyle.selectedBorder : ChatStyle.optionEdge))
            .contentShape(GhostCorner(ChatStyle.radiusInner))
        }
        .buttonStyle(OptionPressStyle())
        .disabled(busy)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(chosen ? "selected" : "not selected")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The page's option does not fade while pressed.
private struct OptionPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct InlineGap: LayoutValueKey { static let defaultValue: CGFloat? = nil }

private extension View {
    /// The space after this child in an `InlineFlow`, in place of the width of a space.
    func inlineGap(_ gap: CGFloat) -> some View { layoutValue(key: InlineGap.self, value: gap) }
}

/// Lays views out like a line of text: left to right on shared baselines, then a new line from the left edge once the width runs out.
private struct InlineFlow: Layout {
    let space: CGFloat

    private struct Line {
        var items: [(index: Int, size: CGSize, baseline: CGFloat, gap: CGFloat)] = []
        var width: CGFloat = 0
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var height: CGFloat { ascent + descent }
    }

    private func lines(in width: CGFloat, _ subviews: Subviews) -> [Line] {
        var lines = [Line()]
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            var baseline = subview.dimensions(in: .unspecified)[.firstTextBaseline]
            let gap = subview[InlineGap.self] ?? space
            // A word wider than the line, such as a path or CJK text, gets a line of its own and wraps inside it.
            let tooWide = width.isFinite && size.width > width
            if tooWide {
                let fitted = ProposedViewSize(width: width, height: nil)
                size = subview.sizeThatFits(fitted)
                baseline = subview.dimensions(in: fitted)[.firstTextBaseline]
            }
            let last = lines.count - 1
            if !lines[last].items.isEmpty, tooWide || lines[last].width + size.width > width { lines.append(Line()) }
            let at = lines.count - 1
            lines[at].items.append((index, size, baseline, gap))
            lines[at].width += size.width + gap
            lines[at].ascent = max(lines[at].ascent, baseline)
            lines[at].descent = max(lines[at].descent, size.height - baseline)
            if tooWide { lines.append(Line()) }
        }
        return lines.filter { !$0.items.isEmpty }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = lines(in: proposal.width ?? .infinity, subviews)
        let widest = all.map { line in line.width - (line.items.last?.gap ?? 0) }.max() ?? 0
        return CGSize(width: widest, height: all.reduce(0) { $0 + $1.height })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // The proposed width, since the rounded bounds can be a hair narrower than the line that set them and would break it again.
        for line in lines(in: proposal.width ?? .infinity, subviews) {
            var x = bounds.minX
            for item in line.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + line.ascent - item.baseline), proposal: ProposedViewSize(item.size))
                x += item.size.width + item.gap
            }
            y += line.height
        }
    }
}
