import GhostShellKit
import SwiftUI

/// The form the selection bar turns into to name a new parent for the chosen sessions, and to say where it goes when they sit in different places.
/// Create stays pressable while a place is still to choose, and says what is missing, as the page's does.
struct OrganiseParentForm: View {
    @Environment(OrganiseModel.self) private var organise
    let making: OrganiseModel.Making
    @State private var text: String
    @State private var place = ""
    @State private var missing = false
    @State private var saving = false
    @FocusState private var focused: Bool
    private let metrics = GhostMetrics.current

    init(making: OrganiseModel.Making) {
        self.making = making
        _text = State(initialValue: making.title)
    }

    private var asks: Bool { making.places.count > 1 }

    private func create() {
        let chosen = making.places.first { $0.key == place }
        if asks && chosen == nil { missing = true; return }
        guard !saving, !OrganiseRules.clean(text).isEmpty else { return }
        saving = true
        Task {
            let made = await organise.makeParent(title: text, place: chosen?.place)
            if !made { saving = false }
        }
    }

    var body: some View {
        let count = OrganiseRules.sessions(making.ids.count)
        VStack(alignment: .leading, spacing: 6) {
            Text("New parent of \(count)").font(.geist(13, relativeTo: .footnote)).foregroundStyle(Color.ghost.sidebarForeground)
            TextField("Title", text: $text)
                .focused($focused)
                .font(.geist(metrics.rowFont, relativeTo: .body))
                .foregroundStyle(Color.ghost.sidebarForeground)
                .submitLabel(.done)
                .textFieldStyle(.plain)
                .onSubmit { create() }
                .onEscape { organise.cancelParent() }
                .onChange(of: text) { _, new in if new.count > OrganiseRules.titleMax { text = String(new.prefix(OrganiseRules.titleMax)) } }
                .padding(.horizontal, 8)
                .frame(minHeight: metrics.input)
                .background(Color.ghost.background, in: RoundedRectangle(cornerRadius: GhostRadius.md))
                .overlay(RoundedRectangle(cornerRadius: GhostRadius.md).strokeBorder(Color.ghost.ring, lineWidth: 1))
                .accessibilityLabel("Title of the new parent of \(count)")
            HStack(spacing: 0) {
                if asks {
                    Picker("Where the new parent goes", selection: $place) {
                        Text("Choose where it goes").tag("")
                        ForEach(making.places) { Text($0.label).tag($0.key) }
                    }
                    .pickerStyle(.menu)
                    .font(.geist(13, relativeTo: .footnote))
                    .tint(missing && place.isEmpty ? Color.ghost.destructive : Color.ghost.sidebarForeground)
                    .onChange(of: place) { missing = false }
                    .accessibilityLabel("Where the new parent goes")
                }
                Spacer(minLength: 4)
                Button { create() } label: {
                    Text("Create").font(.geist(13, weight: .medium, relativeTo: .footnote)).foregroundStyle(Color.ghost.sidebarForeground)
                        .padding(.horizontal, 10).frame(minHeight: metrics.target).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                Button { organise.cancelParent() } label: {
                    Text("Cancel").font(.geist(13, relativeTo: .footnote)).foregroundStyle(Color.ghost.sidebarMuted)
                        .padding(.horizontal, 10).frame(minHeight: metrics.target).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 10).padding(.top, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New parent session")
        .onAppear { focused = true }
    }
}
