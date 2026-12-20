import GhostShellKit
import SwiftUI

/// The page's toast: a card above the foot of the screen with the note, a warning icon for a failure, and an Undo button when the note has one.
/// A swipe right or down, or a tap, takes it away.
struct OrganiseToast: View {
    let note: OrganiseModel.Note
    let dismiss: () -> Void
    @State private var drag: CGSize = .zero
    private let shape = GhostShape(GhostRadius.lg)

    var body: some View {
        HStack(spacing: 6) {
            if note.problem {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ghost.warningForeground)
                    .padding(.trailing, 4).accessibilityHidden(true)
            }
            Text(note.text)
                .font(.geist(13, weight: .medium, relativeTo: .footnote))
                .foregroundStyle(Color.ghost.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let undo = note.undo {
                Button { dismiss(); undo() } label: {
                    Text(note.undoLabel)
                        .font(.geist(12, weight: .medium, relativeTo: .caption))
                        .foregroundStyle(Color.ghost.popover)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(Color.ghost.foreground, in: RoundedRectangle(cornerRadius: 4))
                        .padding(10).contentShape(Rectangle()).padding(-10)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color.ghost.popover, in: shape)
        .overlay(shape.strokeBorder(Color.ghost.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.1), radius: 6, y: 4)
        .padding(16)
        .offset(x: max(drag.width, 0), y: max(drag.height, 0))
        .opacity(1 - min(1, Double(max(drag.width, drag.height)) / 200))
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .gesture(DragGesture(minimumDistance: 8).onChanged { drag = $0.translation }.onEnded { value in
            if max(value.translation.width, value.translation.height) > 45 { dismiss() } else { withAnimation { drag = .zero } }
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(note.problem ? "Problem: \(note.text)" : note.text)
        .accessibilityAction(named: "Dismiss") { dismiss() }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
