import SwiftUI

/// A short line that something went wrong. The page draws it as red text with no icon, and the Mac still shows a triangle with ordinary text (docs/parity.md 13.16b).
struct Notice: View {
    let text: String
    var body: some View {
        #if os(iOS)
        Text(text)
            .font(.geist(14))
            .foregroundStyle(Color.ghost.destructive)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        #else
        Warning(text: text, mac: true)
        #endif
    }
}

/// A line that needs a look but is not a failure: the page's warning alert, a triangle with text in the warning colour.
struct Warning: View {
    let text: String
    /// The Mac's own look for a problem line: ordinary text and the 14pt size.
    var mac = false
    var body: some View {
        Label {
            Text(text).foregroundStyle(mac ? Color.ghost.foreground : Color.ghost.warningForeground).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(mac ? Color.ghost.warning : Color.ghost.warningForeground)
        }
        .font(.geist(mac ? 14 : 13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
