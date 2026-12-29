import GhostShellKit
import SwiftUI

/// The banners at the top of the sidebar: sign-in, out of usage, switched by itself, Chrome, update, then the one-time passkey offer after a password sign-in.
public struct BannerStack: View {
    @Environment(AppModel.self) private var model
    @State private var state = BannersState()
    @State private var height: CGFloat = 0
    @State private var shown: CGFloat = 0
    @State private var remaining: CGFloat = .infinity
    /// The passkey offer: nil until a password sign-in earns it, then asking, then added for a few seconds.
    @State private var offer: Offer?
    @State private var offerBusy = false
    @State private var offerProblem = ""
    private enum Offer { case asking, added }
    private var presence = AccountsPresence.shared
    @FocusState private var forceFocused: Bool
    private let limit: CGFloat

    /// `limit` is the most height the stack may take, so the list keeps its share.
    public init(limit: CGFloat = .infinity) { self.limit = limit }

    private var cards: [BannerCard] {
        // The Accounts screen shows the Chrome banner itself.
        let accounts = model.index?.features?.accounts == true
        let server = !state.absent ? state.banners.map { shownBanners(bannerCards($0), accounts: accounts, accountsOpen: presence.open) } ?? [] : []
        return server + (offerCard.map { [$0] } ?? [])
    }

    private var offerCard: BannerCard? {
        switch offer {
        case nil: nil
        case .asking?: passkeyOfferCard(busy: offerBusy, problem: offerProblem)
        case .added?: passkeyAddedCard()
        }
    }

    public var body: some View {
        Group {
            if !cards.isEmpty {
                ScrollView {
                    VStack(spacing: 0.5 * GhostMetrics.current.rem) {
                        ForEach(cards) { card in
                            BannerCardView(card: card, problem: state.refusal(for: card), busy: state.pending.contains(card.kind) || (card.kind == .update && state.forcing),
                                           onAction: { act(card) }, onForce: { force() }, onDismiss: { dismiss(card) }, forceFocus: $forceFocused)
                        }
                    }
                    .padding(.horizontal, 0.5 * GhostMetrics.current.rem)
                    .padding(.bottom, 0.5 * GhostMetrics.current.rem)
                    // The page's offers have no margin above the first one, and the phone keeps its 8pt.
                    .padding(.top, macOr(0, 0.5 * GhostMetrics.current.rem))
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .flatScrollEdges()
                // A Mac with a mouse keeps a gutter for a scroll bar that is only hidden, which narrows the cards.
                .scrollIndicators(macOr(.never, .automatic))
                .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentSize.height - $0.visibleRect.maxY) } action: { _, left in remaining = left }
                .frame(height: min(height, limit))
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { shown = $0 }
                // The page fades the end of a long stack out rather than cutting it with a rule: min(12%, 2.5rem), shrinking to nothing over the last 4rem of scroll (public/app.css:1992, :3374).
                .overlay(alignment: .bottom) {
                    let rem = GhostMetrics.current.rem
                    let fade = min(shown * 0.12, 2.5 * rem) * min(1, remaining / (4 * rem))
                    if height > shown + 1 && fade > 0.5 {
                        LinearGradient(colors: [.clear, Color.ghost.sidebar], startPoint: .top, endPoint: .bottom).frame(height: fade).allowsHitTesting(false)
                    }
                }
            }
        }
        .task(id: model.passkeyOfferDue) { if await model.takePasskeyOffer() { offer = .asking } }
        .task(id: offer == .added) {
            guard offer == .added else { return }
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            offer = nil
        }
        .task(id: model.visible) {
            guard model.visible, let client = model.client else { return }
            while true {
                await state.load(client)
                guard await pause(state.absent ? bannerAbsentPoll : state.polling) else { return }
            }
        }
        #if os(macOS)
        // The page asks in its own dialog over the window. A system alert sits in a narrow card.
        .onChange(of: state.asking != nil) { _, open in
            if open {
                model.navigator.raise("force", keys: { key in
                    guard key == .escape else { return false }
                    state.asking = nil
                    return true
                }, AnyView(ForceDialog(question: state.asking?.question ?? "", cancel: { state.asking = nil }, confirm: confirmForce)))
            } else {
                model.navigator.lower("force")
                forceFocused = true
            }
        }
        .onDisappear {
            state.asking = nil
            model.navigator.lower("force")
        }
        #else
        .alert("Force restart \u{201C}GhostShell\u{201D}?", isPresented: Binding(get: { state.asking != nil }, set: { if !$0 { state.asking = nil } }), presenting: state.asking) { _ in
            Button("Cancel", role: .cancel) {}
            Button("Force restart", role: .destructive, action: confirmForce)
        } message: { ask in
            Text(ask.question)
        }
        #endif
    }

    private func confirmForce() {
        if let card = cards.first(where: { $0.kind == .update }), let client = model.client { Task { await state.forceRestart(card, client) } }
    }

    private func act(_ card: BannerCard) {
        guard let client = model.client else { return }
        let banners = state.banners
        Task {
            switch card.kind {
            case .login: await state.press(card, client) { try await $0.bannerSignIn(account: banners?.login?.accountId) }
            case .update: await state.press(card, client) { try await $0.update() }
            case .out:
                guard let to = banners?.accounts?.out?.to else { return }
                await state.press(card, client, reload: true) { _ = try await $0.use(account: to.id); return nil }
            case .chrome: await state.press(card, client, reload: true) { _ = try await $0.chromeOpen(); return nil }
            case .auto: break
            case .passkey: addPasskey()
            }
        }
    }

    private func addPasskey() {
        guard let client = model.client, let support = model.passkeySupport else { return }
        offerProblem = ""
        offerBusy = true
        Task {
            defer { offerBusy = false }
            do {
                _ = try await client.addPasskey(using: support)
                offer = .added
            } catch { offerProblem = passkeyFailureWords(error) }
        }
    }

    private func dismiss(_ card: BannerCard) {
        guard let client = model.client else { return }
        Task {
            switch card.kind {
            case .auto: await state.press(card, client, reload: true) { _ = try await $0.seenAutoSwitch(); return nil }
            case .chrome: await state.press(card, client, reload: true) { _ = try await $0.chromeSeen(); return nil }
            case .passkey: offer = nil
            default: break
            }
        }
    }

    private func force() {
        guard let client = model.client else { return }
        Task { await state.askToForce(client) }
    }
}

#if os(macOS)
/// The page's question dialog: a wide card, left aligned, with Cancel and the red action at the right. A press outside it answers nothing, as on the page.
private struct ForceDialog: View {
    let question: String
    let cancel: () -> Void
    let confirm: () -> Void
    @FocusState private var cancelFocused: Bool

    var body: some View {
        let rem = GhostMetrics.current.rem
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea().contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Force restart \u{201C}GhostShell\u{201D}?").font(.geist(1.125 * rem, weight: .semibold)).ghostLeading(1.125 * rem, 1.75 / 1.125).foregroundStyle(Color.ghost.foreground)
                Text(question).font(.geist(0.875 * rem)).ghostLeading(0.875 * rem, 1.25 / 0.875).foregroundStyle(Color.ghost.mutedForeground).fixedSize(horizontal: false, vertical: true).padding(.top, 0.375 * rem)
                HStack(spacing: 0.5 * rem) {
                    Spacer()
                    Button("Cancel", action: cancel).buttonStyle(.ghost(.outline, size: .offer)).keyboardShortcut(.cancelAction).focused($cancelFocused)
                    Button("Force restart") { cancel(); confirm() }.buttonStyle(.ghost(.destructive, size: .offer))
                }
                .padding(.top, rem)
            }
            .padding(1.5 * rem)
            .frame(maxWidth: 32 * rem, alignment: .leading)
            .background(Color.ghost.background, in: GhostShape(GhostRadius.lg))
            .overlay(GhostShape(GhostRadius.lg).strokeBorder(Color.ghost.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.1), radius: 8, y: 8)
            .padding(rem)
        }
        .onAppear { cancelFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}
#endif
