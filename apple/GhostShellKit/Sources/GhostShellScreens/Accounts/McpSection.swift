import GhostShellKit
import SwiftUI

/// The chat's MCP servers in the context popover, each with its state and a Reload button. One reload runs at a time, as on the page.
struct McpSection: View {
    let mcp: McpList
    let reloading: String?
    let problem: (name: String, text: String)?
    let reload: (String) -> Void

    private var rem: CGFloat { GhostMetrics.current.rem }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("MCP servers").font(macOr(.geist(0.75 * rem, weight: .medium), .headline)).foregroundStyle(macOr(Color.ghost.mutedForeground, .primary))
            if mcp.running {
                VStack(alignment: .leading, spacing: 0.75 * rem) {
                    ForEach(mcpRows(mcp.servers)) { row in line(row) }
                }
                .padding(.top, 0.5 * rem)
            } else {
                Text("This chat is not running. Its servers load fresh when it next starts.")
                    .font(macOr(.geist(0.75 * rem), .caption)).foregroundStyle(macOr(Color.ghost.mutedForeground, .secondary))
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 0.5 * rem)
            }
        }
    }

    private func line(_ row: McpRow) -> some View {
        let busy = reloading == row.name
        let error = problem?.name == row.name ? problem?.text : row.error
        return VStack(alignment: .leading, spacing: 0.25 * rem) {
            HStack(spacing: 0.75 * rem) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: row.name).font(macOr(.geist(0.875 * rem), .body))
                    HStack(spacing: 0.375 * rem) {
                        dot(row.tone)
                        Text(row.state).font(macOr(.geist(0.75 * rem), .caption)).foregroundStyle(macOr(Color.ghost.mutedForeground, .secondary))
                    }
                }
                Spacer(minLength: 0)
                if row.reloadable {
                    Button { reload(row.name) } label: {
                        if busy { HStack(spacing: 0.375 * rem) { Spinner(size: .mini); Text("Reloading") } } else { Text("Reload") }
                    }
                    .buttonStyle(.ghost(.outline, size: .xs))
                    .disabled(reloading != nil)
                    .accessibilityLabel("Reload \(row.name)")
                    .accessibilityValue(busy ? "Reloading" : "")
                }
            }
            if let error {
                Text(verbatim: error).font(macOr(.geist(0.75 * rem), .caption)).foregroundStyle(macOr(Color.ghost.destructive, .red))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func dot(_ tone: McpTone) -> some View {
        let side = 0.5 * rem
        switch tone {
        case .ok: Circle().fill(Color.ghost.success).frame(width: side, height: side)
        case .wait: Circle().fill(Color.ghost.warning).frame(width: side, height: side)
        case .problem: Circle().fill(Color.ghost.destructive).frame(width: side, height: side)
        case .idle: Circle().strokeBorder(Color.ghost.mutedForeground, lineWidth: 1.5).frame(width: side, height: side)
        }
    }
}
