import Foundation

// NOTE: [8 Nov 2026] EK - The send route is the one the web page's widget prompt uses (`prompt` in public/ui/session.js), and the icon files are the
// ones public/ui/widget.js fetches as `../vendor/<name>`. If either moves, a widget's button and its icons stop working.

extension GhostShellClient {
    /// Sends a widget's prompt as the owner's message, in the mode the prompt box would use. The reply is the chat's status.
    /// `mayHaveLanded` is for a prompt that must not go twice, see `post`.
    public func sendPrompt(sessionID: String, text: String, mode: String?, mayHaveLanded: Bool = false) async throws -> ChatStatus {
        guard !sessionID.isEmpty, !sessionID.contains("/") else { throw GhostShellError.badPath(sessionID) }
        return try await post("api/sessions/\(sessionID)/send", json: PromptBody(text: text, mode: mode), mayHaveLanded: mayHaveLanded)
    }

    /// Asks the server for a widget's `data_source`, as the page does. The reply is the JSON object `{data, at}` or `{error}`, handed back as text so the
    /// frame gets it as written and the app never reads the data.
    public func widgetData(source: JSONValue) async throws -> String {
        // Longer than the usual 15 seconds, because the server may make several `gh` calls of up to 20 seconds each.
        let reply = try await data("POST", "api/widget-data", body: Data(#"{"source":\#(source.compact())}"#.utf8), contentType: "application/json",
                                   timeout: 120)
        guard (try? JSONSerialization.jsonObject(with: reply)) is [String: Any] else { throw GhostShellError.server(status: 0) }
        return String(decoding: reply, as: UTF8.self)
    }

    /// The icon font or its stylesheet, as the server ships them.
    public func widgetIconFile(_ file: WidgetIconFile) async throws -> Data {
        try await data("GET", "vendor/\(file.rawValue)")
    }

    private struct PromptBody: Encodable, Sendable {
        var text: String
        var mode: String?
    }
}

public enum WidgetIconFile: String, Sendable {
    case font = "tabler-icons.woff2"
    case styles = "tabler-icons.min.css"
}
