import Foundation

// Ported from public/ui/computers.js, chat.js, approvals.js and sessions-list.js. The words are the page's, so change them together.

/// One line of a project's "Runs on" menu. A nil `computer` is this Mac.
public struct RunsOnItem: Hashable, Sendable, Identifiable {
    public var computer: String?
    public var label: String
    public var value: String?
    public var checked: Bool
    public var id: String { computer ?? "here" }
}

/// What is asked when the linked computer is offline.
public struct OfflineQuestion: Hashable, Sendable {
    /// The computer the retry still names as where the screen said it starts.
    public var computer: String
    public var heading: String
    public var detail: String
    /// Nil when this Mac cannot start the session, so there is only Close.
    public var action: String?
    /// The folder and account the question showed, which the start then posts.
    public var folder: String
    public var account: ChipAccountPost?

    /// Reads what the question names, the accounts only when the refusal carries an account card, and words it.
    public static func reading(_ offline: OfflineStart, changed: Bool, client: GhostShellClient) async -> OfflineQuestion {
        let accounts = offline.accountCard == nil ? nil : (try? await client.accounts())?.accounts
        let home = (try? await client.folders())?.first
        return LinkedRules.offlineQuestion(offline, changed: changed, accounts: accounts, home: home)
    }
}

public enum LinkedRules {
    // MARK: Rows

    /// A session on another computer with nothing waiting on it here, so there is no panel to open.
    public static func isAway(_ row: SessionRow) -> Bool { row.remote.map { ($0.waits ?? "").isEmpty } ?? false }

    /// The claude.ai address a row opens in place of its panel, or nil to open the panel.
    public static func browser(_ row: SessionRow) -> URL? { isAway(row) ? row.remote.flatMap { page($0.url) } : nil }

    /// A web address, or nil for anything else the server might send.
    public static func page(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }

    // MARK: The panel and the draft

    public static func elsewhereTitle(_ remote: RemoteHost) -> String { "This session runs on \(remote.computer)" }

    public static func elsewhereDescription(_ remote: RemoteHost) -> String {
        remote.cards ? "Read it and reply to it on claude.ai." : "Read it, reply to it and answer its prompts on claude.ai."
    }

    /// The page's `max-height: 48rem`, where a media query's rem is always 16: a short window with the dock up drops the icon and title.
    public static func elsewhereShort(windowHeight: Double, docked: Bool) -> Bool { docked && windowHeight <= 48 * 16 }

    public static func startsOn(_ computer: LinkedComputer) -> String { "Starts on \(computer.name) in \(computer.folder)" }

    /// The computer a new session will start on, as `/api/new` works it out: through its group's project, or else its parent's. Nil is this Mac.
    public static func draftComputer(_ index: SessionIndex?, group: String?, parent: String?) -> LinkedComputer? {
        guard let index else { return nil }
        let up = group == nil ? parent.flatMap { OrganiseRules.root(index, $0) } : nil
        let held = index.groups.first { g in g.id == group || g.sessions.contains { $0.id == up?.id } }
        return index.projects.first { $0.id == held?.project }?.runsOn
    }

    // MARK: The project menu

    /// This Mac, the computers online now, and the linked one even when it is not among them. A nil `list` is still being read.
    public static func runsOnItems(linked: LinkedComputer?, list: ComputerList?) -> [RunsOnItem] {
        func item(_ c: LinkedComputer?, _ value: String?) -> RunsOnItem {
            RunsOnItem(computer: c?.id, label: c?.name ?? "This Mac", value: value, checked: c?.id == linked?.id)
        }
        let listed = list?.computers ?? []
        var items = [item(nil, nil)] + listed.map { item($0, $0.folder.isEmpty ? nil : $0.folder) }
        if let linked, !listed.contains(where: { $0.id == linked.id }) { items.append(item(linked, list == nil ? nil : "Offline")) }
        return items
    }

    public static func runsOnNotes(_ list: ComputerList?) -> [String] {
        guard let list else { return ["Looking for computers"] }
        let none = list.computers.isEmpty && list.failed.isEmpty ? ["No computer is online. Run claude remote-control on one."] : []
        return none + list.failed.map { failure in failure.account.map { "\($0): \(failure.error)" } ?? failure.error }
    }

    // MARK: An offline start

    /// `changed` says an earlier answer no longer holds. `accounts` are read for a refusal that carries an account card.
    public static func offlineQuestion(_ offline: OfflineStart, changed: Bool, accounts: [Account]?, home: String?) -> OfflineQuestion {
        let line = chipAccount(card: offline.accountCard, accounts: accounts, named: offline.account)
        var why = offline.cannot ?? ""
        if why.isEmpty, let line, !line.ok {
            why = line.state == .signedOut ? "\(line.name) is signed out. Sign it in first." : "The account it would start on is no longer listed."
        }
        let place = offline.folder == home ? "your home folder" : TerminalRules.inHome(offline.folder, home: home ?? "")
        let lead = changed ? "The folder or account changed, so nothing was started." : "Nothing was started."
        let detail = why.isEmpty
            ? [lead, "Start this session on this Mac instead, in \(place)?", line?.line, line?.replaces].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            : "Nothing was started, and it can't start on this Mac. \(why)"
        return OfflineQuestion(computer: offline.computer, heading: "\(offline.computer) is offline", detail: detail, action: why.isEmpty ? "Start on this Mac" : nil,
                               folder: offline.folder, account: line?.post)
    }

    // MARK: Cards

    /// What stands between the owner and an answer to a linked computer's card, in the page's words.
    public static func farNotes(_ card: PendingApproval) -> [String] {
        guard let remote = card.remote else { return [] }
        return [
            card.cut ? "This is too long to show in full." : nil,
            card.answering ? "Your answer is on its way to \(remote.computer)." : nil,
            card.unreachable ? "GhostShell could not reach the session on \(remote.computer)." : nil,
        ].compactMap { $0 }
    }

    /// The claude.ai link under those lines, for a card that may have to be answered there.
    public static func farLink(_ card: PendingApproval) -> URL? {
        card.cut || card.unreachable ? card.remote.flatMap { page($0.url) } : nil
    }
}
