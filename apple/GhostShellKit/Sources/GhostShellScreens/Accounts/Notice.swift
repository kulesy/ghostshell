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
