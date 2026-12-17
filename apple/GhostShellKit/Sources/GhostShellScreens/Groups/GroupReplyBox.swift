import GhostShellKit
import SwiftUI

/// The box under a card that sends a message to its session. Enter sends, Shift-Enter makes a new line and Esc closes it. On a phone Return makes a new line and Send sends. The card's Reply button closes it, as on the page. Its text is `GroupCards.boxes`,
/// so it survives the card moving to another part of the list.
struct GroupReplyBox: View {
    @Environment(GroupCards.self) private var cards
    let row: SessionRow
    let name: String
    @FocusState private var focused: Bool

    var body: some View {
        let box = cards.box(row.id)
        let shape = GhostShape(GhostRadius.md)
        VStack(alignment: .leading, spacing: Field.gap) {
            field
                .padding(Field.padding)
                // The page's `.input`: its background and `--shadow-xs`, a border in the input colour, and a ring while focused.
                .background { shape.fill(Color.ghost.background).shadow(color: Field.shadow, radius: 1, y: 1) }
                .overlay { shape.strokeBorder(box.problem.isEmpty ? (focused ? Color.ghost.ring : Color.ghost.input) : Color.ghost.destructive, lineWidth: 1) }
                .overlay { if focused { shape.strokeBorder(box.problem.isEmpty ? Color.ghost.ring.opacity(0.5) : Color.ghost.destructive.opacity(0.2), lineWidth: 3).padding(-3) } }
                .overlay(alignment: .topLeading) {
                    if box.text.isEmpty { Text("Message").font(Field.font).foregroundStyle(Color.ghost.mutedForeground).cardLine(0.875, 1.25).padding(Field.hint).allowsHitTesting(false) }
                }
                .disabled(box.sending)
                .accessibilityLabel("Message to \(name)")
                .onKeyPress(.return, phases: .down) { press in
                    guard !press.modifiers.contains(.shift) else { return .ignored }
                    send()
                    return .handled
                }
                .onKeyPress(.escape) {
                    cards.flipBox(row.id)
                    return .handled
                }
            if row.state == .waiting {
                Text("It's waiting on a card in its chat, so this reaches it after you answer that.").font(Field.note).foregroundStyle(Color.ghost.mutedForeground).cardLine(0.8125, 1.25)
            }
            if !box.problem.isEmpty {
                Text("Not sent: \(box.problem)").font(Field.note).foregroundStyle(GroupTint.color(.error)).cardLine(0.8125, 1.25)
            }
            HStack {
                Spacer(minLength: 0)
                Button(box.sending ? "Sending" : "Send", action: send)
                    .buttonStyle(.ghost(.primary, size: Field.send))
                    .disabled(box.sending || box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .id(Self.buttonsID(row.id))
        }
        .onAppear { if cards.focusing == row.id { focused = true } }
        .onChange(of: focused) { _, now in if now { cards.focusing = row.id } }
    }

    /// The box's text. On a Mac a hidden copy of it sets the height, as the page's `field-sizing: content` does, and the editor draws over it.
    @ViewBuilder private var field: some View {
        let editor = TextEditor(text: Binding(get: { cards.box(row.id).text }, set: { cards.boxes[row.id, default: ReplyBoxState()].text = $0 }))
            .font(Field.font)
            .scrollContentBackground(.hidden)
            .focused($focused)
        #if os(macOS)
        let text = cards.box(row.id).text
        Text(text.isEmpty || text.hasSuffix("\n") ? text + " " : text).font(Field.font).cardLine(0.875, 1.25)
            .padding(.horizontal, Field.inset).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .hidden()
            .frame(maxHeight: Field.maxHeight)
            .overlay { editor.cardLine(0.875, 1.25) }
        #else
        editor.frame(minHeight: Field.minHeight, maxHeight: Field.maxHeight)
        #endif
    }

    /// The page's `.input` text area (0.875rem, 1.25rem lines, 0.5rem and 0.75rem of padding, 10rem at most) and `.sub-send-note` (0.8125rem) on a Mac. A phone keeps its own sizes.
    private enum Field {
        #if os(macOS)
        private static let rem = GhostMetrics.current.rem
        static let font = Font.geist(0.875 * rem)
        static let note = Font.geist(0.8125 * rem)
        static let gap = 0.5 * rem
        // The editor draws about 5pt of its own inset on each side.
        static let inset: CGFloat = 5
        // The page's 0.5rem of padding sits inside its 1px border.
        private static let vertical = 0.5 * rem + 1
        static let maxHeight = 10 * rem - 2 * vertical
        static let padding = EdgeInsets(top: vertical, leading: 0.75 * rem - inset, bottom: vertical, trailing: 0.75 * rem - inset)
        static let hint = EdgeInsets(top: vertical, leading: 0.75 * rem, bottom: 0, trailing: 0)
        static let shadow = Color.black.opacity(0.05)
        static let send = GhostButtonStyle.Size.xs
        #else
        static let font = Font.callout
        static let note = Font.footnote
        static let gap: CGFloat = 8
        static let shadow = Color.clear
        static let minHeight: CGFloat = 44
        static let maxHeight: CGFloat = 120
        static let padding = EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        static let hint = EdgeInsets(top: 4, leading: 9, bottom: 4, trailing: 9)
        static let send = GhostButtonStyle.Size.compact
        #endif
    }

    /// The id of the Send row, which the panel scrolls above the keyboard.
    static func buttonsID(_ row: String) -> String { "reply-buttons-\(row)" }

    // On iOS 27 an editor that turns disabled while still focused is refocused on every frame, which hangs the app, so the keyboard goes first.
    private func send() { dismissKeyboard(); Task { await cards.send(row.id, name: name) } }
}
