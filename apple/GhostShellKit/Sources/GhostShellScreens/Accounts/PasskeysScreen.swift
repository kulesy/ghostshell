import GhostShellKit
import SwiftUI

public struct PasskeysScreen: View {
    @Environment(AppModel.self) private var model
    @State private var list: PasskeyList?
    @State private var problem = ""
    @State private var asking: String?
    @State private var adding = false
    /// "Passkey added." or "Passkey removed.", in the page's success colour.
    @State private var status = ""
    @AccessibilityFocusState private var focus: String?
    /// The keyboard's focus on the Mac, which the page moves with `.focus()`. The phone has no keyboard focus to move.
    @FocusState private var keyFocus: String?
    private let rem = GhostMetrics.current.rem

    public init() {}

    private func moveFocus(_ id: String?) {
        focus = id
        #if os(macOS)
        keyFocus = id
        #endif
    }

    public var body: some View {
        // The page spaces this screen by each item's own margin, so the Mac gets its gaps as padding and the phone keeps its even 16pt.
        FlatForm(spacing: macOr(0, 16)) {
            Text(passkeyLead).ghostMuted(macOr(rem, ghostBodySize)).macLeading(rem).fixedSize(horizontal: false, vertical: true)
            if let list {
                VStack(alignment: .leading, spacing: 0) {
                    Rule()
                    if list.passkeys.isEmpty {
                        Text("No passkeys added yet.").ghostMuted(macOr(rem, ghostBodySize)).macLeading(rem).padding(.vertical, macOr(0.85 * rem, 14))
                        Rule()
                    } else {
                        ForEach(list.passkeys) { passkey in
                            row(passkey)
                            Rule()
                        }
                    }
                }
                .padding(.top, macOr(1.25 * rem, 0))
                #if os(iOS)
                phoneAdd(list)
                if !problem.isEmpty { Notice(text: problem) }
                if !status.isEmpty { Text(status).font(.geist(14)).foregroundStyle(Color.ghost.successForeground) }
                if !list.passkeys.isEmpty { Text(passkeyFootnote).ghostMuted(13).fixedSize(horizontal: false, vertical: true) }
                #else
                macAdd(list)
                if !problem.isEmpty { Notice(text: problem, size: 0.875 * rem).padding(.top, 0.85 * rem) }
                if !status.isEmpty { Text(status).font(.geist(0.875 * rem)).foregroundStyle(Color.ghost.successForeground).padding(.top, 0.85 * rem) }
                if !list.passkeys.isEmpty {
                    Text(passkeyFootnote).ghostMuted(0.8125 * rem).macLeading(0.8125 * rem).fixedSize(horizontal: false, vertical: true).padding(.top, 1.5 * rem)
                }
                #endif
            } else {
                if problem.isEmpty { Text("Loading passkeys").ghostMuted(macOr(rem, 14)).macLeading(rem) }
                #if os(macOS)
                // The page's button is there while the list loads, and off until it has.
                Button("Add a passkey") {}.buttonStyle(.ghost(.primary)).disabled(true).padding(.top, 1.25 * rem)
                #endif
                if !problem.isEmpty { Notice(text: problem, size: macOr(0.875 * rem, 14)).padding(.top, macOr(0.85 * rem, 0)) }
            }
        }
        .pageHeader("Passkeys")
        // The page puts focus on Keep when the question opens, and back on Remove when it closes with the passkey still there.
        .onChange(of: asking) { old, new in
            if let new { moveFocus("keep-\(new)") } else if let old, list?.passkeys.contains(where: { $0.id == old }) == true { moveFocus("remove-\(old)") }
        }
        .task { await load() }
    }

    private var pageURL: URL? {
        guard let base = model.address?.baseURL.absoluteString else { return nil }
        return URL(string: (base.hasSuffix("/") ? String(base.dropLast()) : base) + "/#/passkeys")
    }

    /// The page always shows the button and says why it is off. A build with no passkey support, or one the address is not for, cannot add.
    private func phoneAdd(_ list: PasskeyList) -> some View {
        let why = !list.available ? passkeyUnavailable : (canAdd(list) ? nil : passkeyBuildWords)
        return VStack(alignment: .leading, spacing: 8) {
            Button { Task { await add() } } label: { Text(adding ? "Adding a passkey" : "Add a passkey") }
                .buttonStyle(.ghost(.primary))
                .disabled(adding || why != nil)
                .accessibilityFocused($focus, equals: "add")
            if let why { Text(why).ghostMuted(14).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder private func macAdd(_ list: PasskeyList) -> some View {
        if canAdd(list) {
            Button { Task { await add() } } label: { Text(adding ? "Adding a passkey" : "Add a passkey") }
                .buttonStyle(.ghost(.primary))
                .disabled(adding)
                .accessibilityFocused($focus, equals: "add")
                .focused($keyFocus, equals: "add")
                .padding(.top, 1.25 * rem)
        // Without the Associated Domains entitlement for this address the app cannot make one, so the page does the adding.
        } else if let url = pageURL {
            VStack(alignment: .leading, spacing: 2) {
                Text("Add a passkey from the page in a browser.").font(.geist(14)).foregroundStyle(Color.ghost.foreground)
                Link(url.absoluteString, destination: url).font(.geist(14)).phoneField()
                    .underline().foregroundStyle(Color.ghost.foreground)  // The page's links are ink, not system blue.
            }
            .padding(.top, 1.25 * rem)
        }
        if !list.available { Text(passkeyUnavailable).ghostMuted(0.875 * rem).macLeading(0.875 * rem).fixedSize(horizontal: false, vertical: true).padding(.top, 0.5 * rem) }
    }

    private func canAdd(_ list: PasskeyList) -> Bool {
        guard list.available, let support = model.passkeySupport, let address = model.address else { return false }
        return support.allows(address)
    }

    private func row(_ passkey: Passkey) -> some View {
        VStack(alignment: .leading, spacing: macOr(0.5 * rem, 8)) {
            HStack(alignment: macOr(.center, .top), spacing: macOr(rem, 8)) {
                VStack(alignment: .leading, spacing: macOr(0.1 * rem, 3)) {
                    Text(passkeyDevice(passkey)).font(.geist(macOr(rem, ghostBodySize), weight: .semibold)).macLeading(rem).foregroundStyle(Color.ghost.foreground)
                    let meta = [passkey.rpId, "Added \(passkeyDate(passkey.created))", lastUsedWords(passkey.used)].filter { !$0.isEmpty }
                    // The page wraps the pieces with a gap between them: 0.9rem, which is 14.4pt on the phone.
                    FlowLayout(spacing: 0.9 * rem, lineSpacing: 0) { ForEach(meta, id: \.self) { Text($0).macLeading(0.75 * rem) } }
                        .font(.geistMono(macOr(0.75 * rem, 12))).foregroundStyle(Color.ghost.mutedForeground)
                }
                Spacer(minLength: 8)
                if asking != passkey.id {
                    Button("Remove") { asking = passkey.id }
                        .buttonStyle(.ghost(.outline, size: .compact))
                        .accessibilityFocused($focus, equals: "remove-\(passkey.id)")
                        .focused($keyFocus, equals: "remove-\(passkey.id)")
                        .accessibilityLabel("Remove the passkey for \(passkey.device.isEmpty ? "an unknown browser" : passkey.device), added \(passkeyDate(passkey.created))")
                }
            }
            if asking == passkey.id {
                HStack(spacing: macOr(0.9 * rem, 8)) {
                    Text("Remove this passkey?").font(.geist(macOr(0.875 * rem, 14))).foregroundStyle(Color.ghost.foreground)
                    Button("Keep") { asking = nil }.buttonStyle(.ghost(.outline, size: .compact))
                        .accessibilityFocused($focus, equals: "keep-\(passkey.id)")
                        .focused($keyFocus, equals: "keep-\(passkey.id)")
                    Button("Remove") { Task { await remove(passkey.id) } }.buttonStyle(.ghost(.destructive, size: .compact))
                }
                // Escape cancels the question, as the page's group does.
                .onEscape { asking = nil }
            }
        }
        .padding(.vertical, macOr(0.85 * rem, 14))
    }

    private func load() async {
        guard let client = model.client, let origin = model.address?.origin else { return }
        do { list = try await client.passkeys(origin: origin) } catch is CancellationError {} catch { problem = "Could not load passkeys: \(error.localizedDescription)" }
    }

    private func remove(_ id: String) async {
        problem = ""
        status = ""
        defer { asking = nil }
        guard let client = model.client else { return }
        do {
            list?.passkeys = try await client.removePasskey(id: id)
            status = "Passkey removed."
            moveFocus("add")
        } catch { problem = error.localizedDescription }
    }

    private func add() async {
        guard let client = model.client, let support = model.passkeySupport else { return }
        problem = ""
        status = ""
        adding = true
        defer { adding = false }
        do {
            list?.passkeys = try await client.addPasskey(using: support)
            status = "Passkey added."
        } catch {
            // Backing out of the system sheet is a choice, so it has no words.
            problem = passkeyFailureWords(error)
        }
    }
}
