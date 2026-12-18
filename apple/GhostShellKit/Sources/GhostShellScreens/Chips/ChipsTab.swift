#if os(macOS)
import GhostShellKit
import SwiftUI

/// The sidebar's Chips tab, under the top bar: the inbox icon, the word Chips and how many chips wait. It shows only on a server that has the page, and only while chips
/// wait or the page is open, as the page's tab does (`.chips-tab` in public/app.css).
struct ChipsTab: View {
    @Environment(AppModel.self) private var model
    private let k = GhostMetrics.current.rem

    var body: some View {
        let index = model.index
        let count = index?.chipCount ?? 0
        let current = model.navigator.page == chipsPage
        if index?.features?.chips == true, count > 0 || current {
            Button { model.navigator.show(page: chipsPage) { ChipsScreen() } } label: {
                HStack(spacing: 0.5 * k) {
                    PageIcon(.inbox, size: k)
                    Text("Chips").frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                    Text("\(count)")
                        .font(.geist(0.75 * k, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Color.ghost.primaryForeground)
                        .padding(.horizontal, 0.4 * k)
                        .frame(minWidth: 1.25 * k, minHeight: 1.25 * k)
                        .background(Color.ghost.primary, in: Capsule())
                        .accessibilityLabel("\(count) waiting")
                }
                .font(.geist(0.875 * k, weight: .medium))
                .foregroundStyle(current ? Color.ghost.accentForeground : Color.ghost.sidebarForeground)
                .padding(.horizontal, 0.625 * k)
                .frame(height: 2 * k)
                .background(current ? Color.ghost.accent : .clear, in: GhostShape(GhostRadius.md))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chips")
            .accessibilityValue("\(count) waiting")
            .accessibilityAddTraits(current ? .isSelected : [])
            .padding(.horizontal, 0.5 * k)
            .padding(.bottom, 0.5 * k)
        }
    }
}

/// What `Navigator.page` holds while the Chips page shows, so the sidebar marks its tab.
let chipsPage = "chips"
#endif
