import GhostShellKit
import SwiftUI

/// The page's toast for a write: a card at the foot of the screen with a warning icon for a problem and an Open button for a start. It goes after
/// a few seconds, and a swipe right or down takes it away.
struct NoteBar: View {
    @Environment(AppModel.self) private var model
    /// The sidebar keeps its own note, so a move made there does not show again over a routine screen beside it.
    var onSidebar = false

    private var current: RoutineNote? { onSidebar ? model.routines.sidebarNote : model.routines.note }
    private func clear() { if onSidebar { model.routines.sidebarNote = nil } else { model.routines.note = nil } }

    var body: some View {
        if let note = current {
            let shape = GhostShape(GhostMetrics.current.lg)
            HStack(spacing: 6) {
                if note.isProblem {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 14)).foregroundStyle(Color.ghost.warningForeground).padding(.trailing, 4).accessibilityHidden(true)
                }
                Text(note.text).font(.geist(13, weight: .medium)).foregroundStyle(Color.ghost.foreground).frame(maxWidth: .infinity, alignment: .leading)
                if let id = note.open {
                    Button { model.navigator.openSession(id) } label: {
                        Text("Open").font(.geist(12, weight: .medium)).foregroundStyle(Color.ghost.popover)
                            .padding(.horizontal, 8).frame(height: 24).background(Color.ghost.foreground, in: GhostShape(4))
                            .frame(minWidth: macOr(CGFloat(0), 44), minHeight: macOr(CGFloat(0), 44)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(maxWidth: macOr(CGFloat(356), .infinity))
            .background(Color.ghost.popover, in: shape)
            .overlay { shape.strokeBorder(Color.ghost.border, lineWidth: 1) }
            .shadow(color: .black.opacity(0.1), radius: 6, y: 4)
            .padding(macOr(CGFloat(24), 16))
            .transition(.opacity)
            .gesture(DragGesture(minimumDistance: 10).onEnded { drag in
                if drag.translation.width > 45 || drag.translation.height > 45 { clear() }
            })
            .task(id: note.id) {
                try? await Task.sleep(for: .seconds(note.open == nil ? 6 : 10))
                if !Task.isCancelled, current?.id == note.id { clear() }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Dismiss") { clear() }
        }
    }
}

extension View {
    /// Puts the note bar over the foot of a screen.
    func noteBar(onSidebar: Bool = false) -> some View { overlay(alignment: macOr(.bottomTrailing, .bottom)) { NoteBar(onSidebar: onSidebar) } }
}

/// The page's quiet line while a list or form loads, at the top of the pane.
struct LoadingLine: View {
    let text: String

    var body: some View {
        Text(text).ghostMuted(ghostBodySize).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A list or form that did not load, as the page draws it: the sentence in red and an outline button under it, between two rules on a list.
struct ListFailure: View {
    let text: String
    var button = "Try again"
    var ruled = true
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if ruled { Rule() }
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.geist(ghostBodySize)).foregroundStyle(Color.ghost.destructive).fixedSize(horizontal: false, vertical: true)
                if let action { Button(button, action: action).buttonStyle(.ghost(.outline, size: .compact, radius: pageButtonRadius)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, ruled ? 14 : 0)
            if ruled { Rule() }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }
}

/// The page's alert line under a row: an outline triangle and 13pt text, in red or in amber for a retry.
struct RowAlert: View {
    let text: String
    var tint = Color.ghost.destructive

    var body: some View {
        HStack(alignment: .top, spacing: 6.4) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(tint).frame(width: 16, height: 16).padding(.top, 1).accessibilityHidden(true)
            Text(text).font(.geist(13)).foregroundStyle(tint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2.4)
        .accessibilityElement(children: .combine)
    }
}

/// A form row: the label above the control, then the hint and the server's message for the field in red, all down one leading edge like the web page's Field.
struct FormField<Control: View>: View {
    let label: String
    var hint: String?
    var message: String?
    @ViewBuilder var control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.geist(14, weight: .medium)).foregroundStyle(Color.ghost.foreground)
            control.multilineTextAlignment(.leading)
            if let hint { Text(hint).ghostMuted(13).fixedSize(horizontal: false, vertical: true) }
            if let message { FieldMessage(text: message) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// The server's sentence for a field, in red under it.
struct FieldMessage: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle.fill").font(.geist(13)).foregroundStyle(Color.ghost.destructive).fixedSize(horizontal: false, vertical: true)
    }
}

/// The Group box: plain text, with the names used before offered the way the page's datalist offers them. The Mac suggests as the person types. A phone
/// has a menu beside the box instead, because SwiftUI's typing suggestions are macOS only.
struct SuggestField<Tag: Hashable>: View {
    let label: String
    @Binding var text: String
    let options: [String]
    var invalid = false
    var focus: FocusState<Tag?>.Binding
    let tag: Tag

    var body: some View {
        HStack(spacing: 4) {
            field
            #if os(iOS)
            if !options.isEmpty {
                Menu {
                    ForEach(options, id: \.self) { option in Button(option) { text = option } }
                } label: {
                    Image(systemName: "chevron.down").font(.footnote).foregroundStyle(Color.ghost.mutedForeground).phoneIconTouch()
                }
                .fixedSize()
                .accessibilityLabel("\(label) choices")
            }
            #endif
        }
        .ghostInput(invalid: invalid)
    }

    @ViewBuilder private var field: some View {
        let plain = TextField("", text: $text).accessibilityLabel(label).autocorrectionDisabled().phoneField(focus, tag)
        #if os(macOS)
        plain.textInputSuggestions(matches, id: \.self) { Text($0).textInputCompletion($0) }
        #else
        plain
        #endif
    }

    // A datalist narrows to the names that contain what is typed and leaves out one already typed in full.
    private var matches: [String] {
        let typed = text.trimmingCharacters(in: .whitespaces)
        return options.filter { (typed.isEmpty || $0.localizedCaseInsensitiveContains(typed)) && $0 != typed }
    }
}

/// A select that starts with Default, and keeps a value the lists lack.
struct ChoicePicker: View {
    let label: String
    @Binding var value: String
    let choices: [Choice]

    var body: some View {
        // A menu whose label is a full-width row drawn as an input, because a Picker's own menu button is only as tall as its text.
        Menu {
            Picker(label, selection: $value) {
                ForEach(choices) { Text($0.label).tag($0.value).disabled($0.disabled) }
            }
        } label: {
            HStack(spacing: 8) {
                Text(choices.first { $0.value == value }?.label ?? value)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.ghost.mutedForeground)
            }
            .ghostInput()
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        #endif
        .accessibilityLabel(label)
    }
}

/// The page's note under the three selects.
let defaultFollowsNote = "Default follows Claude Desktop's settings for the folder."

/// The page's corner for a button at phone width: `--radius-md` of 0.4375rem less 2px. The Mac's bevel ignores it.
let pageButtonRadius: CGFloat = 5

/// The page's buttons at the foot of a form: Save in ink, Cancel in outline and Delete in red, pushed to the far end.
struct FormButtons: View {
    var canDelete: Bool
    var saving: Bool
    var canSave = true
    let delete: () -> Void
    let cancel: () -> Void
    let save: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(saving ? "Saving" : "Save", action: save).buttonStyle(.ghost(.primary, radius: pageButtonRadius)).keyboardShortcut(.defaultAction).disabled(!canSave)
            Button("Cancel", role: .cancel, action: cancel).buttonStyle(.ghost(.outline, radius: pageButtonRadius))
            if canDelete {
                Spacer(minLength: 8)
                Button("Delete", role: .destructive, action: delete).buttonStyle(.ghost(.destructive, radius: pageButtonRadius))
            }
        }
    }
}

extension View {
    /// A control in a phone form is 44pt tall like the ones around it. The Mac is left as it was.
    func phoneField() -> some View {
        #if os(iOS)
        frame(minHeight: 44).contentShape(Rectangle())
        #else
        self
        #endif
    }

    /// A path or a cron line is typed as it is, so the keyboard does not capitalise it. The Mac has no such keyboard.
    func noAutoCaps() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }

    /// A text field that takes focus from anywhere in its 44pt row, because the frame alone leaves the 11pt above and below dead.
    func phoneField<Tag: Hashable>(_ focus: FocusState<Tag?>.Binding, _ tag: Tag) -> some View {
        #if os(iOS)
        focused(focus, equals: tag).frame(minHeight: 44).contentShape(Rectangle()).onTapGesture { focus.wrappedValue = tag }
        #else
        focused(focus, equals: tag)
        #endif
    }
}

/// The folder a new routine or scheduled session starts in. The Mac's home is the server's own, but a phone's is the app's sandbox, so it starts empty and
/// takes the server's home from `api/folders`.
var startFolder: String {
    #if os(iOS)
    ""
    #else
    NSHomeDirectory()
    #endif
}

/// The zone the page names in the schedule and date hints.
let serverZoneWords = "in the GhostShell server's time zone"

/// The page's radio pair, a dot and a label per option side by side. A phone makes each a 44pt target, because UIKit's segmented control stays 31pt tall.
struct PhoneRadios<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(label: String, value: Value)]

    var body: some View {
        // The page's radio is 1.25rem on a finger and 1rem on a pointer, with 1.5rem between the choices.
        let size: CGFloat = macOr(16, 20)
        HStack(spacing: 24) {
            ForEach(options, id: \.label) { option in
                let chosen = selection == option.value
                Button { selection = option.value } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle().strokeBorder(chosen ? Color.ghost.primary : Color.ghost.input, lineWidth: 1).background(Circle().fill(chosen ? Color.ghost.primary : Color.ghost.card))
                            if chosen { Circle().fill(Color.ghost.primaryForeground).frame(width: size * 0.4, height: size * 0.4) }
                        }
                        .frame(width: size, height: size)
                        Text(option.label).font(.geist(14)).foregroundStyle(Color.ghost.foreground).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .frame(minHeight: GhostMetrics.current.target).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.label)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}

/// A list row's text with its controls beside it, or under it when the pane is too narrow. A phone always puts them under, so no row wraps its buttons.
struct RowLayout<Info: View, Controls: View>: View {
    @ViewBuilder var info: Info
    @ViewBuilder var controls: Controls

    var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 8) { info; controls }
        #else
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) { info; Spacer(minLength: 8); controls }
            VStack(alignment: .leading, spacing: 8) { info; controls }
        }
        #endif
    }
}
