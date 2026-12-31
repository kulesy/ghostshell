import GhostShellKit
import SwiftUI

/// The page's Settings pane (public/ui/settings.js): how far a session's send_session goes with no card. Only a tap on a row writes it.
public struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var state = SettingsState()
    @AccessibilityFocusState private var focused: SendReach?
    /// The group's one tab stop on the Mac, as a native radio group has.
    @FocusState private var groupFocused: Bool
    private let rem = GhostMetrics.current.rem

    public init() {}

    private var progress: String { state.saving ? "Saving" : state.status }

    public var body: some View {
        // The page's sizes are in rem, which is 15pt on the Mac and 16pt on a phone, so the phone keeps the sizes it had.
        FlatForm(spacing: 0) {
            if let shown = state.shown {
                VStack(alignment: .leading, spacing: 0.25 * rem) {
                    Text(sendReachTitle).font(.geist(rem, weight: .semibold)).foregroundStyle(Color.ghost.foreground).ghostLeading(rem).accessibilityAddTraits(.isHeader)
                    Text(sendReachLead).ghostMuted(0.875 * rem).ghostLeading(0.875 * rem).fixedSize(horizontal: false, vertical: true)
                }
                choices(shown)
                    .padding(.top, rem)
                Text(sendReachNote).ghostMuted(0.8125 * rem).ghostLeading(0.8125 * rem).fixedSize(horizontal: false, vertical: true).padding(.top, rem)
            } else if state.problem.isEmpty {
                Text("Loading settings").ghostMuted(macOr(rem, 14))
            }
            if !progress.isEmpty { Text(progress).ghostMuted(0.8125 * rem).padding(.top, 0.5 * rem) }
            if !state.problem.isEmpty { Notice(text: state.problem, size: macOr(0.875 * rem, 14)).padding(.top, macOr(0.85 * rem, 14)) }
            // Only a build from apple/scripts/phone.mjs carries a commit.
            if let commit = Bundle.main.object(forInfoDictionaryKey: "GSCommit") as? String, !commit.isEmpty {
                Text("Build " + commit.prefix(7)).ghostMuted(0.8125 * rem).padding(.top, rem)
            }
        }
        .pageHeader("Settings")
        .task { if let client = model.client { await state.load(client) } }
        // The page puts the focus back on the chosen radio after a refusal (public/ui/settings.js:36). Clearing first makes it move even when it already sits there.
        .onChange(of: state.refusals) {
            focused = nil
            Task { @MainActor in
                focused = state.shown
                #if os(macOS)
                groupFocused = true
                #endif
            }
        }
        // The page's line is role="status", so Saving is announced as well as Saved. (public/ui/settings.js:82).
        .onChange(of: progress) { if !progress.isEmpty { AccessibilityNotification.Announcement(progress).post() } }
    }

    private func choose(_ reach: SendReach) {
        guard let client = model.client, !state.saving || state.shown == reach else { return }
        Task { await state.pick(reach, client) }
    }

    private func choices(_ shown: SendReach) -> some View {
        let all = SendReach.allCases
        let list = VStack(alignment: .leading, spacing: 0) {
            Rule()
            ForEach(all, id: \.self) { reach in
                row(reach, chosen: shown == reach, ring: groupFocused)
                Rule()
            }
        }
        #if os(macOS)
        // A native radio group is one tab stop, and the arrow keys move the choice and take it. The rows' own focus is off so Tab does not stop on each.
        return list
            .focusable()
            .focused($groupFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                let step: Int
                switch press.key {
                case .upArrow, .leftArrow: step = -1
                case .downArrow, .rightArrow: step = 1
                default: return .ignored
                }
                guard !state.saving, let at = all.firstIndex(of: shown) else { return .handled }
                choose(all[(at + step + all.count) % all.count])
                return .handled
            }
        #else
        return list
        #endif
    }

    // SwiftUI has no radio trait, so a row is a button that reads as selected, with its words after its name.
    private func row(_ reach: SendReach, chosen: Bool, ring: Bool) -> some View {
        let button = Button {
            choose(reach)
        } label: {
            HStack(alignment: .top, spacing: 0.6 * rem) {
                RadioDisc(chosen: chosen, faded: state.saving && !chosen, ring: ring && chosen).padding(.top, macOr(0.15625 * rem, 0.5))
                VStack(alignment: .leading, spacing: 0.1 * rem) {
                    HStack(spacing: macOr(0.4 * rem, 6)) {
                        Text(reach.choiceName).font(.geist(0.875 * rem, weight: .medium)).foregroundStyle(Color.ghost.foreground).ghostLeading(0.875 * rem)
                        if reach.isDefault {
                            Text("Default").font(.geist(0.75 * rem, weight: .medium)).foregroundStyle(Color.ghost.foreground)
                                .padding(.horizontal, 0.5 * rem).padding(.vertical, 0.125 * rem)
                                .overlay { Capsule().strokeBorder(Color.ghost.border, lineWidth: 1) }
                        }
                    }
                    Text(reach.choiceWords).ghostMuted(0.8125 * rem).ghostLeading(0.8125 * rem).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 0.75 * rem)
            .frame(minHeight: GhostMetrics.current.target, alignment: .top)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The page fades only the unchosen radios while a save runs, and the words stay at full strength, so the row is not disabled.
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityRespondsToUserInteraction(!(state.saving && !chosen))
        .accessibilityFocused($focused, equals: reach)
        #if os(macOS)
        return button.focusable(false)
        #else
        return button
        #endif
    }
}

/// The page's radio with its accent colour: a filled disc with a light dot when chosen, and a filled circle with a grey rim when not. A finger gets the page's 1.25rem.
/// `faded` is the native disabled look while a save runs, and `ring` is the focus ring the group's one tab stop shows on the chosen radio.
private struct RadioDisc: View {
    let chosen: Bool
    var faded = false
    var ring = false

    // The page's WebKit radio, read from its pixels: white with a grey rim in light, grey with a lighter rim in dark, each paler while disabled.
    private var fill: Color { faded ? Color(light: .init(0.96), dark: .init(0.352)) : Color(light: .init(1), dark: .init(0.352)) }
    private var rim: Color { faded ? Color(light: .init(0.858), dark: .init(0.497)) : Color(light: .init(0.566), dark: .init(0.617)) }

    var body: some View {
        let size: CGFloat = macOr(GhostMetrics.current.rem, 20)
        ZStack {
            if chosen {
                Circle().fill(Color.ghost.primary)
                Circle().fill(Color.ghost.primaryForeground).frame(width: size * 0.4, height: size * 0.4)
            } else {
                Circle().fill(fill)
                Circle().strokeBorder(rim, lineWidth: macOr(1, 1.5))
            }
        }
        .frame(width: size, height: size)
        .overlay { if ring { Circle().strokeBorder(Color.ghost.ring.opacity(0.5), lineWidth: 3).padding(-3) } }
        .accessibilityHidden(true)
    }
}
