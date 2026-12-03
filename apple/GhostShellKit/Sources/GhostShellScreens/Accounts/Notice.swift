import SwiftUI

/// The page's `.notice`: 14pt text in the destructive colour with no icon, announced the way its role="alert" is.
struct Notice: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.geist(14))
            .foregroundStyle(Color.ghost.destructive)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { announce() }
            .onChange(of: text) { announce() }
    }

    private func announce() { if !text.isEmpty { AccessibilityNotification.Announcement(text).post() } }
}

/// The page's warning `Alert` (public/ui/form-parts.js:8): a triangle and 13pt words in the warning text colour, not announced.
struct WarningNote: View {
    let text: String
    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .font(.geist(13))
        .foregroundStyle(Color.ghost.warningForeground)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
