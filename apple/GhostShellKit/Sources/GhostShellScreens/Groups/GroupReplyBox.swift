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
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: Binding(get: { cards.box(row.id).text }, set: { cards.boxes[row.id, default: ReplyBoxState()].text = $0 }))
                .font(.callout)
                .scrollContentBackground(.hidden)
                .focused($focused)
                .frame(minHeight: 44, maxHeight: 120)
                .padding(4)
                // The page's `.input`: its background, a border in the input colour, and a ring while focused.
                .background(Color.ghost.background, in: shape)
                .overlay { shape.strokeBorder(box.problem.isEmpty ? (focused ? Color.ghost.ring : Color.ghost.input) : Color.ghost.destructive, lineWidth: 1) }
                .overlay { if focused { shape.strokeBorder(Color.ghost.ring.opacity(0.5), lineWidth: 3).padding(-3) } }
                .overlay(alignment: .topLeading) {
                    if box.text.isEmpty { Text("Message").font(.callout).foregroundStyle(Color.ghost.mutedForeground).padding(.horizontal, 9).padding(.vertical, 4).allowsHitTesting(false) }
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
                Text("It's waiting on a card in its chat, so this reaches it after you answer that.").font(.footnote).foregroundStyle(Color.ghost.mutedForeground)
            }
            if !box.problem.isEmpty {
                Text("Not sent: \(box.problem)").font(.footnote).foregroundStyle(GroupTint.color(.error))
            }
            HStack {
                Spacer(minLength: 0)
                Button(box.sending ? "Sending" : "Send", action: send)
                    .buttonStyle(.ghost(.primary, size: .compact))
                    .disabled(box.sending || box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .id(Self.buttonsID(row.id))
        }
        .onAppear { if cards.focusing == row.id { focused = true } }
        .onChange(of: focused) { _, now in if now { cards.focusing = row.id } }
    }

    /// The id of the Send row, which the panel scrolls above the keyboard.
    static func buttonsID(_ row: String) -> String { "reply-buttons-\(row)" }

    // On iOS 27 an editor that turns disabled while still focused is refocused on every frame, which hangs the app, so the keyboard goes first.
    private func send() { dismissKeyboard(); Task { await cards.send(row.id, name: name) } }
}
