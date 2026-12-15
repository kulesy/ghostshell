import GhostShellKit
import SwiftUI

/// The page's toast: a card with the note, a warning icon for a failure, and a button when the note has an action such as Undo.
/// A swipe right or down, or a tap, takes it away. The pointer or focus on it holds its time, as on the page.
struct OrganiseToast: View {
    @Environment(ToastCenter.self) private var toasts
    let note: ToastCenter.Note
    /// The card's whole width, 356 on the Mac. Nil fills what it is given, as the page does at phone width.
    var width: CGFloat?
    let dismiss: () -> Void
    @State private var drag: CGSize = .zero
    @FocusState private var focused: Bool
    private let shape = GhostShape(GhostRadius.lg)

    var body: some View {
        HStack(spacing: 6) {
            if note.problem {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ghost.warningForeground)
                    .frame(width: 16, height: 16).padding(.leading, -3).padding(.trailing, 4).accessibilityHidden(true)
            }
            Text(verbatim: note.text)
                .font(.geist(13, weight: .medium, relativeTo: .footnote))
                .foregroundStyle(Color.ghost.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let action = note.action {
                Button { dismiss(); action.run() } label: {
                    Text(action.label)
                        .font(.geist(12, weight: .medium, relativeTo: .caption))
                        .foregroundStyle(Color.ghost.popover)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(Color.ghost.foreground, in: RoundedRectangle(cornerRadius: 4))
                        .padding(10).contentShape(Rectangle()).padding(-10)
                }
                .buttonStyle(.plain)
                .focused($focused)
            }
        }
        .padding(16)
        .frame(width: width)
        .background(Color.ghost.popover, in: shape)
        .overlay(shape.strokeBorder(Color.ghost.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.1), radius: 6, y: 4)
        .offset(x: max(drag.width, 0), y: max(drag.height, 0))
        .opacity(1 - min(1, Double(max(drag.width, drag.height)) / 200))
        .contentShape(Rectangle())
        .onHover { toasts.pointer = $0 }
        .onChange(of: focused) { _, now in toasts.focus = now }
        .onTapGesture { dismiss() }
        .gesture(DragGesture(minimumDistance: 8).onChanged { drag = $0.translation }.onEnded { value in
            if max(value.translation.width, value.translation.height) > 45 { dismiss() } else { withAnimation { drag = .zero } }
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(note.problem ? "Problem: \(note.text)" : note.text)
        .accessibilityAction(named: "Dismiss") { dismiss() }
    }
}
