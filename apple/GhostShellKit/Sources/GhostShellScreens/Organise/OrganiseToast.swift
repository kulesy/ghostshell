import GhostShellKit
import SwiftUI

/// The page's toast: a card with the note, a warning icon for a failure, and a button when the note has an action such as Undo.
/// It goes by a swipe right or down (`ToastSwipe`), its button or its time. The pointer or focus on it holds its time, as on the page.
struct OrganiseToast: View {
    @Environment(ToastCenter.self) private var toasts
    let note: ToastCenter.Note
    /// The card's whole width, 356 on the Mac. Nil fills what it is given, as the page does at phone width.
    var width: CGFloat?
    let dismiss: () -> Void
    @State private var swipe = ToastSwipe()
    @State private var began: Date?
    @State private var out = false
    @State private var size = CGSize.zero
    @State private var actionFrame = CGRect.zero
    @FocusState private var field: Field?
    private enum Field { case card, action }
    private static let space = "toast"
    private let shape = GhostShape(GhostRadius.lg)

    var body: some View {
        ZStack { card }.coordinateSpace(.named(Self.space))
    }

    private var card: some View {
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
                .focused($field, equals: .action)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { actionFrame = $0 }
            }
        }
        // The page's 16 sits inside its 1pt border.
        .padding(17)
        .frame(width: width)
        .background(Color.ghost.popover.shadow(.inner(color: Color.ghost.edgeLight, radius: 0, y: 1)), in: shape.inset(by: 1))
        .background(Color.ghost.popover.shadow(.drop(color: .black.opacity(0.1), radius: 6, y: 4)), in: shape)
        .overlay(shape.strokeBorder(Color.ghost.border, lineWidth: 1))
        .contentShape(Rectangle())
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onHover { toasts.pointer = $0 }
        .onChange(of: field) { _, now in toasts.focus = now != nil }
        // Search closing takes its copy of the note away with no pointer exit, which would hold the note for good.
        .onDisappear { (toasts.pointer, toasts.focus) = (false, false) }
        // A new note reuses this view, so one that comes while the last slides out would stay hidden.
        .onChange(of: note.id) { (swipe, out) = (ToastSwipe(), false) }
        #if os(macOS)
        .focusable()
        .focusEffectDisabled()
        .focused($field, equals: .card)
        .overlay { if field == .card { ring } }
        .background {
            Button("Focus the note") { toasts.remember(); field = .card }
                .keyboardShortcut("t", modifiers: .option).frame(width: 0, height: 0).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        #endif
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space)).onChanged(move).onEnded(release))
        .offset(offset)
        .opacity(out ? 0 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(note.problem ? "Problem: \(note.text)" : note.text)
        .accessibilityAction(named: "Dismiss") { dismiss() }
    }

    /// The page's focus ring, a 1pt ring and a 3pt half-strength one outside it (`app.css:687`, `ghost.css:211`).
    private var ring: some View {
        ZStack {
            shape.inset(by: -2.5).stroke(Color.ghost.ring.opacity(0.5), lineWidth: 3)
            shape.inset(by: -0.5).stroke(Color.ghost.ring, lineWidth: 1)
        }
    }

    private var offset: CGSize {
        let amount = swipe.amount + (out ? (swipe.axis == .x ? size.width : size.height) : 0)
        switch swipe.axis {
        case .x: return CGSize(width: amount, height: 0)
        case .y: return CGSize(width: 0, height: amount)
        case nil: return .zero
        }
    }

    private func move(_ value: DragGesture.Value) {
        if began == nil {
            guard !out, !actionFrame.insetBy(dx: -10, dy: -10).contains(value.startLocation) else { return }
            began = value.time
        }
        swipe.move(dx: value.translation.width, dy: value.translation.height)
    }

    private func release(_ value: DragGesture.Value) {
        guard let began else { return }
        self.began = nil
        if swipe.dismisses(after: value.time.timeIntervalSince(began)) {
            withAnimation(.easeOut(duration: 0.2)) { out = true }
            let id = note.id
            Task {
                try? await Task.sleep(for: .seconds(0.2))
                if toasts.note?.id == id { dismiss() }
            }
        } else {
            withAnimation(ToastRegion.enter) { swipe = ToastSwipe() }
        }
    }
}
