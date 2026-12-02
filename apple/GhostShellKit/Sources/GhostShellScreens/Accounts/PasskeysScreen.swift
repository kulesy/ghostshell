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

    public init() {}

    public var body: some View {
        FlatForm(spacing: 16) {
            Text(passkeyLead).ghostMuted(ghostBodySize).fixedSize(horizontal: false, vertical: true)
            if let list {
                VStack(alignment: .leading, spacing: 0) {
                    Rule()
                    if list.passkeys.isEmpty {
                        Text("No passkeys added yet.").ghostMuted(ghostBodySize).padding(.vertical, 14)
                        Rule()
                    } else {
                        ForEach(list.passkeys) { passkey in
                            row(passkey)
                            Rule()
                        }
                    }
                }
                #if os(iOS)
                phoneAdd(list)
                if !problem.isEmpty { Notice(text: problem) }
                if !status.isEmpty { Text(status).font(.geist(14)).foregroundStyle(Color.ghost.successForeground) }
                if !list.passkeys.isEmpty { Text(passkeyFootnote).ghostMuted(13).fixedSize(horizontal: false, vertical: true) }
                #else
                macAdd(list)
                #endif
            } else if problem.isEmpty {
                Text("Loading passkeys").ghostMuted()
            }
            #if os(iOS)
            if list == nil, !problem.isEmpty { Notice(text: problem) }
            #else
            if !problem.isEmpty { Notice(text: problem) }
            #endif
        }
        .pageHeader("Passkeys")
        // The page puts focus on Keep when the question opens, and back on Remove when it closes with the passkey still there.
        .onChange(of: asking) { old, new in
            if let new { focus = "keep-\(new)" } else if let old, list?.passkeys.contains(where: { $0.id == old }) == true { focus = "remove-\(old)" }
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
            VStack(alignment: .leading, spacing: 8) {
                Button { Task { await add() } } label: { Text(adding ? "Adding a passkey" : "Add a passkey") }
                    .buttonStyle(.ghost(.primary))
                    .disabled(adding)
                if !status.isEmpty { Text(status).ghostMuted(14) }
            }
        // Without the Associated Domains entitlement for this address the app cannot make one, so the page does the adding.
        } else if let url = pageURL {
            VStack(alignment: .leading, spacing: 2) {
                Text("Add a passkey from the page in a browser.").font(.geist(14)).foregroundStyle(Color.ghost.foreground)
                Link(url.absoluteString, destination: url).font(.geist(14)).phoneField()
                    .underline().foregroundStyle(Color.ghost.foreground)  // The page's links are ink, not system blue.
            }
        }
        if !list.available { Text(passkeyUnavailable).ghostMuted(13).fixedSize(horizontal: false, vertical: true) }
        if !list.passkeys.isEmpty { Text(passkeyFootnote).ghostMuted(13).fixedSize(horizontal: false, vertical: true) }
    }

    private func canAdd(_ list: PasskeyList) -> Bool {
        guard list.available, let support = model.passkeySupport, let address = model.address else { return false }
        return support.allows(address)
    }

    private func row(_ passkey: Passkey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(passkeyDevice(passkey)).font(.geist(ghostBodySize, weight: macOr(.medium, .semibold))).foregroundStyle(Color.ghost.foreground)
                    let meta = [passkey.rpId, "Added \(passkeyDate(passkey.created))", lastUsedWords(passkey.used)].filter { !$0.isEmpty }
                    #if os(iOS)
                    // The page wraps the pieces with a gap between them.
                    FlowLayout(spacing: 14.4, lineSpacing: 0) { ForEach(meta, id: \.self) { Text($0) } }
                        .font(.geistMono(12)).foregroundStyle(Color.ghost.mutedForeground)
                    #else
                    Text(meta.joined(separator: "   ")).font(.geistMono(12)).foregroundStyle(Color.ghost.mutedForeground)
                    #endif
                }
                Spacer(minLength: 8)
                if asking != passkey.id {
                    Button("Remove") { asking = passkey.id }
                        .buttonStyle(.ghost(.outline, size: .compact))
                        .accessibilityFocused($focus, equals: "remove-\(passkey.id)")
                        .accessibilityLabel("Remove the passkey for \(passkey.device.isEmpty ? "an unknown browser" : passkey.device), added \(passkeyDate(passkey.created))")
                }
            }
            if asking == passkey.id {
                HStack(spacing: 8) {
                    Text("Remove this passkey?").font(.geist(14)).foregroundStyle(Color.ghost.foreground)
                    Button("Keep") { asking = nil }.buttonStyle(.ghost(.outline, size: .compact))
                        .accessibilityFocused($focus, equals: "keep-\(passkey.id)")
                    Button("Remove") { Task { await remove(passkey.id) } }.buttonStyle(.ghost(.destructive, size: .compact))
                }
            }
        }
        .padding(.vertical, 14)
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
            status = macOr("", "Passkey removed.")
            focus = "add"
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
