import GhostShellKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

public struct SignInScreen: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var password = ""
    @State private var failure: GhostShellError?
    /// Set by a press with nothing typed. The page's field is `required`, so the browser shows its own problem text there.
    @State private var empty = false
    @State private var working = false
    @State private var offer = PasskeyOffer(options: false, why: "")
    @State private var passkeyWorking = false
    @FocusState private var focus: Field?
    @Environment(\.colorScheme) private var scheme

    private enum Field { case address, password }
    private static let top = "top"
    private static let buttons = "buttons"

    #if os(iOS)
    private static let addressPrompt = "https://mac.tailnet.ts.net"
    #else
    private static let addressPrompt = "http://localhost:4310"
    #endif

    public init() {}

    // Where an error shows follows what the person can change: a bad or unreachable address sits under the address, a refused password under the password.
    private var addressProblem: String? {
        switch failure { case .badAddress?, .unreachable?: failure?.errorDescription; default: nil }
    }
    private var passwordProblem: String? {
        if empty { return "Please fill out this field." }
        return switch failure { case .wrongPassword?, .locked?, .server?, .refused?: failure?.errorDescription; default: nil }
    }

    public var body: some View {
        GeometryReader { screen in
            // The card sits in the middle of the screen, and the keyboard lifts it as it lifts the page's.
            ScrollViewReader { scroll in
                ScrollView {
                    card
                        .frame(maxWidth: 24 * Self.rem)
                        // The page's gate pads 2.5rem from 48rem wide and 1.5rem below, which the phone's 24 already is.
                        .padding(macOr(screen.size.width >= 768 ? 2.5 * Self.rem : 1.5 * Self.rem, 24))
                        .frame(maxWidth: .infinity, minHeight: screen.size.height, alignment: .center)
                        .id(Self.top)
                }
                .scrollBounceBehavior(.basedOnSize)
                // On the phone the keyboard scrolls the card up under the status bar, so it goes back to the middle once the keyboard leaves or a sign-in fails. The Mac stays where it is.
                // While the password has the keyboard, the buttons sit just above it, since on the SE the keyboard covers the foot of the card.
                #if os(iOS)
                .onChange(of: focus) { focus == nil ? scroll.scrollTo(Self.top, anchor: .top) : revealButtons(scroll) }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in revealButtons(scroll) }
                .onChange(of: failure == nil) { scroll.scrollTo(Self.top, anchor: .top) }
                #endif
            }
        }
        .background(Self.ground.ignoresSafeArea())
        .onAppear {
            address = model.addressText
            // Safari on iOS does not raise the keyboard on autofocus, so the phone opens centred without it.
            #if !os(iOS)
            focus = address.isEmpty ? .address : .password
            #endif
        }
        // Waits for the typing to settle before asking the typed address whether it has a passkey.
        .task(id: address) {
            offer = PasskeyOffer(options: false, why: "")
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let answer = await model.offersPasskey(address: address)
            if !Task.isCancelled { offer = answer }
        }
        #if os(iOS)
        // The passkey is listed in the keyboard's suggestions, as the page lists it in the password field's autofill. A sign-in under way pauses it.
        .task(id: offer.options && !passkeyWorking && !working ? address : nil) { await listenForAutoFill() }
        #endif
    }

    private var card: some View {
        VStack(spacing: 1.5 * Self.rem) {
            VStack(spacing: 0.375 * Self.rem) {
                ShellMark().frame(width: 2.625 * Self.rem, height: 2.625 * Self.rem).foregroundStyle(Color.ghost.foreground).padding(.bottom, 0.375 * Self.rem)
                wordmark
                    .padding(.bottom, 0.375 * Self.rem)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("GhostShell")
                    .accessibilityAddTraits(.isHeader)
                Text("Sign in to talk to your sessions on this Mac.")
                    .font(.geist(0.875 * Self.rem, relativeTo: .subheadline))
                    .ghostLeading(0.875 * Self.rem, macOr(1.25 / 0.875, 1.3))
                    .foregroundStyle(Color.ghost.mutedForeground)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Self.rem) {
                field("Address", problem: addressProblem, focused: focus == .address) {
                    TextField("Address", text: $address, prompt: Text(Self.addressPrompt).foregroundStyle(Color.ghost.mutedForeground))
                        .focused($focus, equals: .address)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }
                field("Password", problem: passwordProblem, focused: focus == .password) {
                    // The page's password field has no placeholder, the label above it says what it is.
                    SecureField(text: $password, prompt: Text("")) { Text("Password") }
                        .onChange(of: password) { empty = false }
                        #if os(iOS)
                        .textContentType(.password)
                        #endif
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(signIn)
                }
            }
            // The page's order: Sign in, then the outline passkey button where the server has a passkey, then the reason when it has none.
            VStack(spacing: 0.75 * Self.rem) {
                Button(action: signIn) {
                    HStack(spacing: 8) {
                        if working { ProgressView().controlSize(.small) }
                        Text(working ? "Signing in" : "Sign in")
                    }
                }
                .buttonStyle(.ghost(.primary, radius: Self.fieldRadius, fills: true, rounded: true))
                .keyboardShortcut(.defaultAction)
                .disabled(working || passkeyWorking)
                #if os(iOS)
                if offer.options {
                    Button(action: signInWithPasskey) {
                        Text(passkeyWorking ? "Signing in" : "Sign in with a passkey")
                    }
                    .buttonStyle(.ghost(.outline, radius: Self.fieldRadius, fills: true, rounded: true))
                    .disabled(working || passkeyWorking)
                } else if !offer.why.isEmpty {
                    Text(offer.why)
                        .font(.geist(0.875 * Self.rem, relativeTo: .subheadline))
                        .foregroundStyle(Color.ghost.mutedForeground)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("passkey-hint")
                }
                #endif
            }
            .id(Self.buttons)
        }
        .textFieldStyle(.plain)
        .padding(1.5 * Self.rem)
        // The card's shadow too is its shape's alone, since a shadow on the whole card falls on each filled field inside it.
        .background(GhostShape(Self.cardRadius, rounded: true).fill(Self.cardFill).shadow(color: .black.opacity(0.06), radius: 2, y: 1))
        .overlay(GhostShape(Self.cardRadius, rounded: true).strokeBorder(Self.line, lineWidth: 1))
    }

    // NOTE: [11 Nov 2026] EK - The sign-in page loads only app.css, so it keeps shadcn's own radii (14 card, 8 field) and not the 2 to 4 of GhostRadius.
    // It has no `ghost.css`, so the Mac page rounds the card and field too, from `--radius` in app.css's own palette, which GhostPalette does not hold.
    private static let rem = GhostMetrics.current.rem
    #if os(macOS)
    private static let cardRadius = 0.625 * rem + 4
    private static let fieldRadius = 0.625 * rem - 2
    private static let fieldHeight = 2.25 * rem
    private static let fieldSize = 0.875 * rem
    private static let ringRadius = fieldRadius + 3
    private static let inputLine = Color(light: .init(0.922), dark: .init(1, alpha: 0.15))
    // app.css's `--ring`, which is lighter than the palette's, and the dark field's 30% tint of `--input`.
    private static let ring = Color(light: .init(0.708), dark: .init(0.556))
    private static let fieldTint = Color(light: .init(1, alpha: 0), dark: .init(1, alpha: 0.045))
    #else
    private static let cardRadius: CGFloat = 14
    private static let fieldRadius: CGFloat = 8
    private static let fieldHeight: CGFloat = 44
    private static let fieldSize: CGFloat = 16
    private static let wordmarkSize: CGFloat = 26
    private static let ringRadius: CGFloat = 9.5
    private static let inputLine = Color.ghost.input
    private static let ring = Color.ghost.ring
    private static let fieldTint = Color.clear
    #endif
    private var problemRing: Double { macOr(scheme == .dark ? 0.4 : 0.2, 0.2) }

    // The page's wordmark graphic. The phone sets it as Geist Mono on two lines.
    @ViewBuilder private var wordmark: some View {
        #if os(macOS)
        Wordmark().fill(Color.ghost.foreground).aspectRatio(3440.0 / 1742.0, contentMode: .fit).frame(width: 6 * Self.rem)
        #else
        VStack(spacing: -6) {
            Text("GHOST")
            Text("SHELL")
        }
        .font(.geistMono(Self.wordmarkSize, weight: .medium, relativeTo: .title))
        .tracking(4)
        .foregroundStyle(Color.ghost.foreground)
        #endif
    }
    // The page's own light grey and white, which GhostPalette's muted, card and border are a shade off.
    private static let ground = Color(light: .init(0.97), dark: .init(0.269))
    private static let cardFill = Color(light: .init(1), dark: .init(0.205))
    private static let line = Color(light: .init(0.922), dark: .init(1, alpha: 0.10))

    private func field<Input: View>(_ label: String, problem: String?, focused: Bool, @ViewBuilder input: () -> Input) -> some View {
        // The page's label and input are one grid, 0.75rem apart on a one-line label, and its notice sits 0.5rem below. The phone gaps the three alike.
        VStack(alignment: .leading, spacing: macOr(0, 12)) {
            Text(label).font(.geist(0.875 * Self.rem, weight: .medium, relativeTo: .subheadline)).foregroundStyle(Color.ghost.foreground)
            input()
                .font(.geist(Self.fieldSize))
                .foregroundStyle(Color.ghost.cardForeground)
                .fieldSurface(Self.cardFill, tint: Self.fieldTint)
                .padding(.horizontal, macOr(0.75 * Self.rem, 12))
                .frame(minHeight: Self.fieldHeight)
                .background(Self.fieldTint, in: GhostShape(Self.fieldRadius, rounded: true))
                // The shadow is the box's alone, so it doesn't fall on the filled field inside.
                .background(GhostShape(Self.fieldRadius, rounded: true).fill(Self.cardFill).shadow(color: .black.opacity(0.05), radius: 1, y: 1))
                .overlay(GhostShape(Self.fieldRadius, rounded: true)
                    .strokeBorder(problem != nil ? Color.ghost.destructive : focused ? Self.ring : Self.inputLine, lineWidth: 1))
                .overlay {
                    if problem != nil || focused {
                        GhostShape(Self.ringRadius, rounded: true)
                            .strokeBorder((problem != nil ? Color.ghost.destructive : Self.ring).opacity(problem != nil ? problemRing : 0.5), lineWidth: 3)
                            .padding(-3)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.top, macOr(0.75 * Self.rem - 0.3 * 0.875 * Self.rem, 0))
            if let problem {
                Text(problem)
                    .font(.geist(0.875 * Self.rem, relativeTo: .subheadline))
                    .ghostLeading(0.875 * Self.rem, macOr(1.25 / 0.875, 1.3))
                    .foregroundStyle(Color.ghost.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, macOr(0.5 * Self.rem, 0))
                    .accessibilityLabel("\(label) problem. \(problem)")
            }
        }
    }

    #if os(iOS)
    // Only for the password, so a tall card at a large text size never scrolls the address being typed off the top.
    private func revealButtons(_ scroll: ScrollViewProxy) {
        if focus == .password { scroll.scrollTo(Self.buttons, anchor: .bottom) }
    }
    #endif

    private func signIn() {
        guard !working, !passkeyWorking else { return }
        // Sign in stays live with nothing typed. The page's required field says so in its own words and takes the focus.
        guard !password.isEmpty else { empty = true; focus = .password; return }
        working = true
        failure = nil
        Task {
            do {
                try await model.signIn(address: address, password: password)
                password = ""
            } catch {
                failure = error as? GhostShellError ?? .unreachable
                if addressProblem == nil { password = "" }
                focus = addressProblem == nil ? .password : .address
            }
            working = false
        }
    }

    #if os(iOS)
    private enum AutoFillEnd: Sendable { case signedIn, renew, failed(any Error) }

    // The server forgets a challenge after five minutes, so the request starts over every four, as public/login.js does.
    private func listenForAutoFill() async {
        // The offer can still be the last address's while a new one is typed, so an address this build may not use ends AutoFill without a word.
        guard offer.options, !passkeyWorking, !working, let support = self.model.passkeySupport, let typed = ServerAddress(self.address), support.allows(typed) else { return }
        let (model, address) = (self.model, self.address)
        while !Task.isCancelled {
            let end = await withTaskGroup(of: AutoFillEnd.self) { group in
                group.addTask {
                    do { try await model.signInWithPasskey(address: address, fromAutoFill: true); return .signedIn } catch { return .failed(error) }
                }
                group.addTask { try? await Task.sleep(for: .seconds(240)); return .renew }
                defer { group.cancelAll() }
                return await group.next() ?? .renew
            }
            guard !Task.isCancelled else { return }
            switch end {
            case .signedIn: return
            case .renew: continue
            // The person backed out of Face ID, or the server had no options this time. AutoFill stays quiet and asks again.
            case .failed(let error) where error is CancellationError || error is PasskeyAutoFillNotReady:
                try? await Task.sleep(for: .seconds(error is CancellationError ? 5 : 30))
            case .failed(let error):
                empty = false
                failure = error as? GhostShellError ?? .unreachable
                return
            }
        }
    }
    #endif

    private func signInWithPasskey() {
        guard !working, !passkeyWorking else { return }
        passkeyWorking = true
        failure = nil
        empty = false
        focus = nil
        Task {
            do {
                try await model.signInWithPasskey(address: address)
            } catch is CancellationError {
                // Backing out of the system sheet is a choice, so nothing shows.
            } catch {
                failure = error as? GhostShellError ?? .unreachable
            }
            passkeyWorking = false
        }
    }
}
