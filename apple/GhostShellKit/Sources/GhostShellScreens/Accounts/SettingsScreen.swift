import GhostShellKit
import SwiftUI

/// The page's Settings pane (public/ui/settings.js): how far a session's send_session goes with no card. Only a tap on a row writes it.
public struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var state = SettingsState()
    @AccessibilityFocusState private var focused: SendReach?

    public init() {}

    private var progress: String { state.saving ? "Saving" : state.status }

    public var body: some View {
        FlatForm(spacing: 0) {
            if let shown = state.shown {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sendReachTitle).font(.geist(16, weight: .semibold)).foregroundStyle(Color.ghost.foreground).ghostLeading(16).accessibilityAddTraits(.isHeader)
                    Text(sendReachLead).ghostMuted().ghostLeading(14).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Rule()
                    ForEach(SendReach.allCases, id: \.self) { reach in
                        row(reach, chosen: shown == reach)
                        Rule()
                    }
                }
                .padding(.top, 16)
                Text(sendReachNote).ghostMuted(13).ghostLeading(13).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
            } else if state.problem.isEmpty {
                Text("Loading settings").ghostMuted()
            }
            if !progress.isEmpty { Text(progress).ghostMuted(13).padding(.top, 8) }
            if !state.problem.isEmpty { Notice(text: state.problem).padding(.top, 14) }
        }
        .pageHeader("Settings")
        .task { if let client = model.client { await state.load(client) } }
        // The page puts the focus back on the chosen radio after a refusal (public/ui/settings.js:36). Clearing first makes it move even when it already sits there.
        .onChange(of: state.refusals) {
            focused = nil
            Task { @MainActor in focused = state.shown }
        }
        // The page's line is role="status", so Saving is announced as well as Saved. (public/ui/settings.js:82).
        .onChange(of: progress) { if !progress.isEmpty { AccessibilityNotification.Announcement(progress).post() } }
    }

    // SwiftUI has no radio trait, so a row is a button that reads as selected, with its words after its name.
    private func row(_ reach: SendReach, chosen: Bool) -> some View {
        Button {
            guard let client = model.client else { return }
            Task { await state.pick(reach, client) }
        } label: {
            HStack(alignment: .top, spacing: 9.6) {
                RadioDisc(chosen: chosen).padding(.top, macOr(2.5, 0.5))
                VStack(alignment: .leading, spacing: 1.6) {
                    HStack(spacing: 6) {
                        Text(reach.choiceName).font(.geist(14, weight: .medium)).foregroundStyle(Color.ghost.foreground).ghostLeading(14)
                        if reach.isDefault {
                            Text("Default").font(.geist(12, weight: .medium)).foregroundStyle(Color.ghost.foreground)
                                .padding(.horizontal, 8).padding(.vertical, 2)
                                .overlay { Capsule().strokeBorder(Color.ghost.border, lineWidth: 1) }
                        }
                    }
                    Text(reach.choiceWords).ghostMuted(13).ghostLeading(13).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
            .frame(minHeight: GhostMetrics.current.target, alignment: .top)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state.saving && !chosen)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityFocused($focused, equals: reach)
    }
}

/// The page's radio with its accent colour: a filled disc with a light dot when chosen, an outlined circle when not. A finger gets the page's 1.25rem.
private struct RadioDisc: View {
    let chosen: Bool

    var body: some View {
        let size: CGFloat = macOr(16, 20)
        ZStack {
            if chosen {
                Circle().fill(Color.ghost.primary)
                Circle().fill(Color.ghost.primaryForeground).frame(width: size * 0.4, height: size * 0.4)
            } else {
                Circle().strokeBorder(macOr(Color.ghost.mutedForeground, Color.ghost.input), lineWidth: macOr(1, 1.5))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
