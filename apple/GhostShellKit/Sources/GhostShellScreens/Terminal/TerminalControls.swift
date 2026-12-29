import GhostShellKit
import SwiftUI

/// The button in the chat's head that opens and closes the terminal panel, shown only in a chat that has a terminal. The Mac draws the page's bare `>_`, filled while the panel
/// is open, and a phone its icon.
struct TerminalToggle: View {
    let chat: ChatContext
    /// Keeps the button's place, unseen, while the chat has no terminal, so the buttons beside it stay put. See https://github.com/kulesy/ghostshell/issues/365.
    var holdsPlace = false

    var body: some View {
        if chat.terminalAvailable {
            button
        } else if holdsPlace {
            button.hidden().accessibilityHidden(true)
        }
    }

    private var button: some View {
        Button { chat.terminalOpen.toggle() } label: {
            PageIcon(.terminal, size: GhostMetrics.current.rem)
        }
        .buttonStyle(.ghost(.ghost, size: .icon, holdsLayout: true))
        .background(chat.terminalOpen ? Color.ghost.accent : .clear, in: GhostShape(GhostRadius.md))
        .help("Terminal")
        .accessibilityLabel("Terminal")
        .accessibilityValue(chat.terminalOpen ? "Open" : "Closed")
    }
}

/// The Run button in the head of a code block. It draws only for a block that is a command, and runs it in the terminal only when tapped.
struct TerminalRunButton: View {
    let block: ChatCodeBlock
    let chat: ChatContext

    var body: some View {
        if chat.terminalAvailable, let runnable = TerminalRules.runnableBlock(language: block.language, text: block.text) {
            Button("Run") { run() }
                .buttonStyle(.borderless).font(ChatStyle.codeAction).foregroundStyle(ChatStyle.text)
                .opacity(runnable.hidden ? 0.5 : 1)
                .phoneIconTouch()
                .disabled(runnable.hidden)
                .help(runnable.hidden ? "This block holds hidden characters, so it cannot be run" : "Run in terminal")
                .accessibilityLabel(runnable.hidden ? "Run in terminal, unavailable because the block holds hidden characters" : "Run in terminal")
        }
    }

    // The block and the terminal are checked again at the tap, as the page does, and a command holding characters the owner cannot see is refused here as well.
    private func run() {
        guard chat.terminalAvailable, let runnable = TerminalRules.runnableBlock(language: block.language, text: block.text) else { return }
        chat.runBlock(runnable.command, hidden: runnable.hidden)
    }
}

extension ChatContext {
    /// What a code block's Run and a bash card's Run again both do: show the terminal, then run the command as a block run, unless it holds characters the owner cannot see.
    func runBlock(_ command: String, hidden: Bool) {
        let store = terminal
        store.start()
        terminalOpen = true
        if hidden {
            store.report("That command holds characters you cannot see, so it was not run.")
            return
        }
        Task { if let problem = await store.run(command, source: .block) { store.report(problem) } }
    }
}
