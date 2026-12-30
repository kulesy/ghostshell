import Foundation

// The words and rules of the notices above a chat's prompt box. They are copied from public/ui/format.js, account-rules.js and holds.js. Change them together.

/// One group of held or undelivered messages from one sender for one reason, placed by its newest message.
public struct HoldGroup: Hashable, Sendable, Identifiable {
    public var key: String
    public var from: String
    public var why: String
    public var ids: [String]
    public var id: String { key }
}

/// What a blocked chat offers, as `blockedPlan` works it out on the page.
public struct BlockedPlan: Hashable, Sendable {
    public var message: String
    public var changeLabel: String
    public var clearLabel: String
    /// The account to sign in, when the pin names one that is signed out.
    public var signIn: AccountRef?
    /// Where the pin is changed or cleared, when it can be there. A routine's pin is edited in the routine's own form.
    public var change: SessionBlock.Pin?
    public var clear: SessionBlock.Pin?
    public var routine: String?
}

public enum ChatNoticeRules {
    private static let causes = [
        "mode-mismatch": "The sender and this chat are in different kinds of permission mode (one bypasses permission prompts and the other asks).",
        "no-mode-asserted": "The sender did not say which permission mode it is in, and this chat bypasses permission prompts.",
        "bypass-default": "This chat is not prompting for permissions, and the CLI holds messages from other sessions by default in that case.",
        "mode-unknown": "The CLI could not tell which permission mode this chat is in.",
        "explicit-setting": "Your Claude Code setting \"crossSessionInbound\" is \"hold\".",
        "managed-setting": "Your organization's managed settings set \"crossSessionInbound\" to \"hold\".",
        "repo-setting": "This project's settings set \"crossSessionInbound\" to \"hold\".",
        "invalid-setting": "A Claude Code settings file has a \"crossSessionInbound\" value the CLI does not recognise, so it holds every message.",
    ]
    private static let ends = [
        "expired": "Nobody approved in time, so none of it reached Claude.",
        "refused": "The CLI began refusing messages from other sessions before anyone approved.",
        "dropped": "Let through by the CLI, then discarded (a rate limit, a repeat or a full queue).",
        "discarded": "This chat ended before anyone approved.",
        "denied": "It was denied, so Claude did not see it.",
    ]

    /// The notice above the prompt box when a message did not send (`session.js:362`).
    public static func notSent(_ reason: String) -> String { "Not sent: \(reason)" }

    /// The newest groups of a holds box. The page shows three.
    public static let heldShown = 3
    public static let unseen = "Claude has seen none of it. GhostShell cannot approve these, as the CLI offers no way to."
    public static let bypassRisk = "This chat is in Bypass permissions, so Claude may act on it without asking."
    public static let hiddenRisk = "This message has hidden characters, so it may say more than it shows."

    /// How long after the cards change a press on Allow or Deny does nothing, as it was aimed at what was there before. The page's `SETTLE_MS`.
    public static let pressSettle: Duration = .milliseconds(500)

    /// What the held cards show. A message held again under the same id counts as a change.
    public static func heldCards(_ holds: [ChatHold], ended: [String]) -> [String] {
        holds.map { "held\n\($0.id)\n\($0.holdID ?? "")" } + ended.map { "ended\n\($0)" }
    }

    public static func takesPress(movedAt: ContinuousClock.Instant?, at now: ContinuousClock.Instant) -> Bool {
        movedAt.map { now - $0 >= pressSettle } ?? true
    }

    /// A hold the CLI can deliver is asked about on a card of its own: the newest `heldShown` are `asked` and `earlier` counts the older ones.
    /// The `rest` are grouped. Ported from Holds in public/ui/holds.js.
    public static func splitHolds(_ holds: [ChatHold]) -> (asked: [ChatHold], earlier: Int, rest: [ChatHold]) {
        func answerable(_ hold: ChatHold) -> Bool { hold.canDeliver && hold.holdID?.isEmpty == false }
        let all = holds.filter(answerable)
        let asked = Array(all.suffix(heldShown))
        return (asked, all.count - asked.count, holds.filter { !answerable($0) })
    }

    /// Why the CLI holds a message from another session.
    public static func holdCause(_ cause: String) -> String { causes[cause] ?? "The CLI gave a reason GhostShell does not know." }

    /// How a hold ends without the message arriving.
    public static func holdEnd(_ outcome: String) -> String { ends[outcome] ?? "The CLI ended the hold without delivering." }

    /// One group per sender and reason, placed by its newest message. The newest `shown` come back, and `hidden` counts the messages in the rest.
    public static func groupHolds(_ list: [(id: String, from: String, why: String)], shown: Int = heldShown) -> (groups: [HoldGroup], hidden: Int) {
        var order: [String] = []
        var by: [String: HoldGroup] = [:]
        for item in list {
            let key = "\(item.from)\n\(item.why)"
            var group = by[key] ?? HoldGroup(key: key, from: item.from, why: item.why, ids: [])
            group.ids.append(item.id)
            by[key] = group
            order.removeAll { $0 == key }
            order.append(key)
        }
        let groups = order.suffix(shown).compactMap { by[$0] }
        return (groups, list.count - groups.reduce(0) { $0 + $1.ids.count })
    }

    /// "Message from X" or "3 messages from X", the start of a held card's heading.
    public static func holdLead(_ count: Int, from: String) -> String {
        (count == 1 ? "Message" : "\(count) messages") + " from \(from.isEmpty ? "another session" : from)"
    }

    /// The row of a chat in the index: a session wherever it sits, or a group's own chat.
    public static func row(_ index: SessionIndex?, _ id: String) -> SessionRow? {
        guard let index else { return nil }
        return OrganiseRules.find(index, id) ?? index.groups.compactMap(\.session).first { $0.id == id }
    }

    /// The line a chat shows while it runs on the overflow of an account that is out of usage, or an empty string. It adds the Chrome limit when the survey
    /// found Chrome on another account than the one the chat runs on.
    public static func spillLine(_ row: SessionRow?, _ accounts: [Account], _ status: ChatStatus? = nil) -> String {
        if OrganiseRules.runningApart(row, status) != nil { return "" }
        let from = OrganiseRules.accountName(accounts, row?.accountSpill)
        let to = OrganiseRules.accountName(accounts, row?.account)
        guard !from.isEmpty, !to.isEmpty else { return "" }
        let away = accounts.first { $0.id == row?.account }.map { OrganiseRules.chromeOnName(accounts, $0) } ?? ""
        return "\(from) is out of usage, so this session runs on \(to) until \(from) resets." + (away.isEmpty ? "" : " Chrome is on \(away), so it can't reach Chrome.")
    }

    /// Why a chat shows one account and runs on another, or an empty string when the two are the same. A blocked row or a wanted account that is out of usage moves
    /// nothing, so only where the chat is says anything. Ported from runningLine in public/ui/account-rules.js. Change them together.
    public static func runningLine(_ row: SessionRow?, _ status: ChatStatus?, _ accounts: [Account]) -> String {
        guard let status, let on = OrganiseRules.runningApart(row, status) else { return "" }
        let was = OrganiseRules.accountName(accounts, on)
        let to = OrganiseRules.accountName(accounts, row?.account)
        guard !was.isEmpty, !to.isEmpty else { return "" }
        let stay = "Still on \(was)"
        if row?.blocked != nil || accounts.first(where: { $0.id == row?.account })?.out != nil { return "\(stay)." }
        if status.pending.contains(where: { !$0.queued }) { return "\(stay) until you answer the request, then it moves to \(to)." }
        if status.state != .idle { return "\(stay) until this turn ends, then it moves to \(to)." }
        if status.jobs == 0 { return "\(stay). Your next message moves it to \(to)." }
        let many = status.jobs > 1
        if accounts.first(where: { $0.id == on })?.out != nil { return "\(was) is out of usage. Your next message moves this session to \(to) and stops its background \(many ? "jobs" : "job")." }
        return "\(stay) until its background \(many ? "jobs end" : "job ends"), then it moves to \(to)."
    }

    /// The line that stands in for the switch button when the session's own pin keeps it where it is, or an empty string when a switch would move it.
    public static func pinnedStay(_ row: SessionRow?, _ accounts: [Account], _ status: ChatStatus? = nil) -> String {
        guard let from = row?.accountFrom, !from.isEmpty, from != "active", OrganiseRules.runningApart(row, status) == nil else { return "" }
        let name = OrganiseRules.accountName(accounts, row?.account)
        return "This session stays on \(name.isEmpty ? "its account" : name) because of a pin, so a switch won't move it. Change the pin to move it."
    }

    /// What a blocked notice offers. `pin` names the session, group or project that holds the pin, and that is where it is cleared or changed.
    public static func blockedPlan(_ blocked: SessionBlock?) -> BlockedPlan? {
        guard let blocked else { return nil }
        let at = blocked.pin.flatMap { pin -> SessionBlock.Pin? in pin.kind == "routine" ? nil : pin }
        // The buttons say whose pin they act on when it is not this session's, so no one rewrites a pin they were not shown.
        let kind = blocked.pin?.kind
        let of = kind == nil || blocked.from == "session" ? "" : kind == "session" ? "that session's" : "the \(kind ?? "")'s"
        let pinWords = of.isEmpty ? "the pin" : "\(of) pin"
        let signedOut = blocked.reason == "signed-out"
        return BlockedPlan(message: blocked.message, changeLabel: "Change \(pinWords)", clearLabel: "Clear \(pinWords)",
                           signIn: signedOut ? blocked.account : nil, change: signedOut ? at : nil,
                           clear: blocked.reason == "removed" ? at : nil, routine: kind == "routine" ? blocked.pin?.id : nil)
    }
}
