import Foundation

/// What the pickers offer and what their buttons say. The names are the web page's (public/ui/model-rules.js), which are Claude Desktop's. The menu built from them is in Rules/ModelMenuRules.swift.
public enum ComposerOptions {
    public struct Choice: Hashable, Sendable, Identifiable {
        public let id: String
        public let label: String
    }

    public static let modes: [Choice] = [("manual", "Manual"), ("acceptEdits", "Accept edits"), ("plan", "Plan"), ("auto", "Auto"), ("bypassPermissions", "Bypass permissions")]
        .map(Choice.init)
    public static let efforts: [Choice] = [("low", "Low"), ("medium", "Medium"), ("high", "High"), ("xhigh", "Extra"), ("max", "Max")].map(Choice.init)
    /// The CLI's own names for its main models, so they name no version. They are the menu's rows until its list arrives.
    public static let aliases: [Choice] = [("opus", "Opus"), ("fable", "Fable"), ("sonnet", "Sonnet"), ("haiku", "Haiku")].map(Choice.init)
    public static let longAlias = Choice(id: "opus[1m]", label: "Opus (1M)")

    /// Opus 5.5 is one fixed model known to take fast mode, which keeps Fast on its button before the list. The list's own flag decides after.
    private static let fastBeforeList = ["claude-opus-5-5"]

    private static func withoutLong(_ model: String) -> String {
        model.replacingOccurrences(of: "[1m]", with: "", options: [.caseInsensitive, .anchored, .backwards])
    }

    /// An alias, with or without `[1m]`, stands for the model the list names by it. Anything else comes back as it is.
    public static func resolve(_ model: String, listed: [ListedModel]?) -> String {
        let base = withoutLong(model)
        guard let found = listed?.first(where: { $0.alias == base }) else { return model }
        return found.id + String(model.dropFirst(base.count))
    }

    /// The CLI lists no `[1m]` ids, so its list is asked about the model without that suffix.
    public static func takesFast(_ model: String?, listed: [ListedModel]?) -> Bool {
        let id = withoutLong(resolve(model ?? "", listed: listed))
        if let found = listed?.first(where: { $0.id == id }) { return found.fast }
        return fastBeforeList.contains(id)
    }

    /// The main rows: the listed models that have an alias, or the aliases themselves before the list and from a server that names none.
    public static func mainModels(listed: [ListedModel]?) -> [Choice] {
        let named = (listed ?? []).filter { $0.alias != nil }
        return named.isEmpty ? aliases : named.map { Choice(id: $0.id, label: $0.label) }
    }

    /// The 1M row is the current Opus, and a list whose main models have no Opus gets none.
    public static func longModel(listed: [ListedModel]?) -> Choice? {
        let named = (listed ?? []).filter { $0.alias != nil }
        if named.isEmpty { return longAlias }
        return named.first { $0.alias == "opus" }.map { Choice(id: "\($0.id)[1m]", label: "\($0.label) (1M)") }
    }

    /// "More models": the 1M Opus, then the CLI's own list without the models already on the main menu.
    public static func moreModels(listed: [ListedModel]?) -> [Choice] {
        let long = [longModel(listed: listed)].compactMap { $0 }
        let held = Set((mainModels(listed: listed) + long).map(\.id))
        return long + (listed ?? []).filter { !held.contains($0.id) }.map { Choice(id: $0.id, label: $0.label) }
    }

    public static func modelName(_ model: String, listed: [ListedModel]? = nil) -> String {
        let id = resolve(model, listed: listed)
        if let item = listed?.first(where: { $0.id == id }) { return item.label }
        if let long = listed?.first(where: { "\($0.id)[1m]" == id }) { return "\(long.label) (1M)" }
        return ChatText.modelLabel(id)
    }

    public static func effortName(_ effort: String) -> String { efforts.first { $0.id == effort }?.label ?? effort }

    public static func modeName(_ mode: String) -> String { modes.first { $0.id == mode }?.label ?? mode }

    /// The line under the Remote Control switch, in the words of public/ui/remote-rules.js.
    public static func remoteNote(_ remote: ChatRemote) -> String {
        switch remote.state {
        case "connected": "Connected. Also listed on claude.ai and in the Claude app"
        case "failed": remote.error.isEmpty ? "Could not connect." : remote.error
        default: "Connecting"
        }
    }
}

extension ComposerOptions.Choice {
    fileprivate init(_ pair: (String, String)) { (id, label) = pair }
}
