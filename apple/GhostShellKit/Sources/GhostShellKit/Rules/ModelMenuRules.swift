import Foundation

/// What the model menu offers and what its button says. Ported from `modelMenu`, `buttonOf` and `buttonLabel` in public/ui/model-rules.js. Change them together. The model and effort names are in ComposerOptions.swift.
public enum ModelMenuRules {
    public static let maxTip = "May use excessive tokens resulting in long response times and may hit token limits. Use sparingly for the hardest tasks."

    /// What a row does when it is chosen. A checked, disabled or note row does nothing.
    public enum Pick: Equatable, Sendable {
        case model(String), effort(String), fast(Bool)
    }

    public struct Row: Identifiable, Equatable, Sendable {
        /// Its kind and value, as the page's, so a row keeps its place when the CLI's list arrives and adds rows before it.
        public var id: String
        public var label: String
        public var checked = false
        public var pick: Pick?
        /// The number key that chooses the row, which the page also draws beside it.
        public var hint: String?
        public var warn = false
        public var tip: String?
        public var disabled = false
        /// Set for the fast mode switch: whether it is on.
        public var isOn: Bool?
    }

    public enum Item: Equatable, Sendable {
        case group(name: String, heading: Bool, rows: [Row])
        case separator
        case submenu(label: String, value: String?, warn: Bool, rows: [Row])
    }

    /// The number key of each row that has one, by the row's label.
    public static func keys(_ items: [Item]) -> [String: String] {
        var keys: [String: String] = [:]
        for case .group(_, _, let rows) in items { for row in rows { keys[row.label] = row.hint } }
        return keys
    }

    /// The menu's items. `listed` is the CLI's models while they are known and nil before, and `error` says why they could not be loaded.
    public static func menu(model: String?, effort: String?, fast: Bool, listed: [ListedModel]?, error: String?) -> [Item] {
        func modelRow(_ choice: ComposerOptions.Choice) -> Row {
            Row(id: "model:\(choice.id)", label: choice.label, checked: choice.id == model, pick: choice.id == model ? nil : .model(choice.id))
        }

        let main = ComposerOptions.mainModels.enumerated().map { n, choice in
            var made = modelRow(choice)
            made.hint = String(n + 1)
            return made
        }

        var efforts = ComposerOptions.efforts.map { choice in
            var made = Row(id: "effort:\(choice.id)", label: choice.label, checked: choice.id == effort, pick: choice.id == effort ? nil : .effort(choice.id))
            if choice.id == "max" { (made.warn, made.tip) = (true, maxTip) }
            return made
        }
        if let effort, !effort.isEmpty, !ComposerOptions.efforts.contains(where: { $0.id == effort }) {
            efforts.append(Row(id: "effort:\(effort)", label: effort, checked: true))
        }

        let more = ComposerOptions.moreModels(listed: listed)
        var models = more.map(modelRow)
        let mainIDs = Set((ComposerOptions.mainModels + [ComposerOptions.longModel]).map(\.id))
        if let model, !model.isEmpty, !mainIDs.contains(model), !more.contains(where: { $0.id == model }) {
            models.append(Row(id: "model:\(model)", label: ChatText.modelLabel(model), checked: true))
        }
        if let error, !error.isEmpty { models.append(Row(id: "note", label: error, disabled: true)) }
        else if listed == nil { models.append(Row(id: "note", label: "Loading models", disabled: true)) }

        var items: [Item] = [
            .group(name: "Model", heading: false, rows: main),
            .separator,
            .submenu(label: "Effort", value: effort.flatMap { $0.isEmpty ? nil : ComposerOptions.effortName($0) }, warn: effort == "max", rows: efforts),
            .separator,
            .submenu(label: "More models", value: nil, warn: false, rows: models),
        ]
        if let model, !model.isEmpty, ComposerOptions.takesFast(model, listed: listed) {
            items += [.separator, .group(name: "Fast mode", heading: true, rows: [Row(id: "fast", label: "Enable fast mode", pick: .fast(!fast), isOn: fast)])]
        }
        return items
    }

    /// The words on the button: the model (nil before there is one), whether Fast shows, the effort (nil when none is set) and whether it is max.
    public struct Button: Equatable, Sendable {
        public var model: String?
        public var fast: Bool
        public var effort: String?
        public var max: Bool

        /// The button's name for assistive technology, which begins with the words it shows.
        public var label: String {
            "\([model ?? "Model", fast ? "Fast" : nil].compactMap { $0 }.joined(separator: " "))\(effort.map { ", \($0) effort" } ?? "")"
        }
    }

    public static func button(model: String?, effort: String?, fast: Bool, listed: [ListedModel]?) -> Button {
        let named = model.flatMap { $0.isEmpty ? nil : $0 }
        return Button(
            model: named.map { ComposerOptions.modelName($0, listed: listed) },
            fast: named != nil && fast && ComposerOptions.takesFast(named, listed: listed),
            effort: effort.flatMap { $0.isEmpty ? nil : ComposerOptions.effortName($0) },
            max: effort == "max")
    }
}
