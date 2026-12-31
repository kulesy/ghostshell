import GhostShellKit
import SwiftUI

/// The widgets of one chat, by the tool call that made each. It lives in `ChatContext.store`, so it lasts one visit to the chat.
@MainActor
final class WidgetStore {
    private var controllers: [String: WidgetController] = [:]
    private let icons: WidgetIcons
    private let client: GhostShellClient
    private let refreshIndex: @MainActor () async -> Void

    init(client: GhostShellClient, refreshIndex: @escaping @MainActor () async -> Void) {
        self.client = client
        self.refreshIndex = refreshIndex
        icons = WidgetIcons.shared(for: client.address)
    }

    /// The widget for this call, made on first sight. A call whose code changed gets a fresh widget, as the web page's new document does.
    func controller(for tool: ToolCall, chat: ChatContext, mode: WidgetMode) -> WidgetController {
        let code = tool.input["widget_code"]?.string ?? ""
        if let held = controllers[tool.id], held.code == code { return held }
        controllers[tool.id]?.shutDown()
        let sessionID = chat.sessionID
        let made = WidgetController(
            code: code, title: tool.input["title"]?.string, mode: mode,
            sendPrompt: { [weak chat, refreshIndex] text in
                guard let chat else { return WidgetController.failed }
                let composer = ComposerModel.of(chat, refreshIndex: refreshIndex)
                composer.notice = ""
                // A widget's button sends its text as the owner's message, in the mode the prompt box would use, and shows as a sending bubble like a typed one.
                let mine = chat.beginSending(SendingMessage(text: text))
                do {
                    let sent = try await chat.client.sendMessage(OutgoingMessage(text: text, mode: chat.status?.mode), to: sessionID)
                    if sent.queued { chat.endSending(mine) }
                    var reply = sent.status
                    if let now = chat.status { (reply.fast, reply.remote) = (now.fast, now.remote) }
                    chat.apply(status: reply)
                    chat.refresh()
                    await refreshIndex()
                    return nil
                } catch {
                    // The widget's bar always says "That did not send", and the prompt box's notice gives the reason, as the page does.
                    chat.endSending(mine)
                    composer.notice = ChatNoticeRules.notSent(error.localizedDescription)
                    return WidgetController.failed
                }
            },
            loadIcons: { [icons, client] in await icons.load(with: client) },
            dataSource: tool.input["data_source"],
            loadData: { [client] source in try await client.widgetData(source: source) })
        controllers[tool.id] = made
        return made
    }
}
