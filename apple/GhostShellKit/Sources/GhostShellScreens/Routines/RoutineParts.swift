import GhostShellKit
import SwiftUI

struct NoteBar: View {
    @Environment(AppModel.self) private var model
    /// The sidebar keeps its own note, so a move made there does not show again over a routine screen beside it.
    var onSidebar = false

    private var current: RoutineNote? { onSidebar ? model.routines.sidebarNote : model.routines.note }
    private func clear() { if onSidebar { model.routines.dismissSidebarNote() } else { model.routines.dismissNote() } }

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
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Dismiss") { clear() }
        }
    }
}

extension View {
    /// Puts the note bar over the foot of a screen. A form passes `belowContent` so the bar takes room under the form and never covers its Save.
    @ViewBuilder
    func noteBar(onSidebar: Bool = false, belowContent: Bool = false) -> some View {
        if belowContent {
            VStack(spacing: 0) {
                self
                NoteBar(onSidebar: onSidebar).frame(maxWidth: .infinity, alignment: macOr(.trailing, .center))
            }
        } else {
            overlay(alignment: macOr(.bottomTrailing, .bottom)) { NoteBar(onSidebar: onSidebar) }
        }
    }
}

// The page's `.routines-body` pads 1.25rem above and 1rem at the sides, and its text is 1rem. A phone keeps 16pt above.
private var bodyTop: CGFloat { macOr(1.25 * GhostMetrics.current.rem, 16) }

struct LoadingLine: View {
    let text: String

    var body: some View {
        Text(text).ghostMuted(GhostMetrics.current.rem).padding(.horizontal, GhostMetrics.current.rem).padding(.top, bodyTop).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ListFailure: View {
    let text: String
    var button = "Try again"
    var ruled = true
    var action: (() -> Void)?

    var body: some View {
        let rem = GhostMetrics.current.rem
        VStack(alignment: .leading, spacing: 0) {
            if ruled { Rule() }
            VStack(alignment: .leading, spacing: 0.5 * rem) {
                Text(text).font(.geist(rem)).foregroundStyle(Color.ghost.destructive).fixedSize(horizontal: false, vertical: true)
                if let action { Button(button, action: action).buttonStyle(.ghost(.outline, size: .compact, radius: pageButtonRadius)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, ruled ? macOr(0.85 * rem, 14) : 0)
            if ruled { Rule() }
        }
        .padding(.horizontal, rem)
        .padding(.top, bodyTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }
}

struct RowAlert: View {
    let text: String
    var tint = Color.ghost.destructive

    var body: some View {
        let scale = GhostMetrics.current.scale
        HStack(alignment: .top, spacing: 6.4 * scale) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 13 * scale)).foregroundStyle(tint).frame(width: 16 * scale, height: 16 * scale).padding(.top, scale).accessibilityHidden(true)
            Text(text).font(.geist(13 * scale)).foregroundStyle(tint).rowLine(13, 1.4).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2.4 * scale)
        .accessibilityElement(children: .combine)
    }
}

// The page sizes a form's labels, hints and gaps in rem (app.css `.routine-field`, `.routine-hint`). A phone's rem is 16, which gives its old 14 and 13.
var labelSize: CGFloat { 0.875 * GhostMetrics.current.rem }
var hintSize: CGFloat { 0.8125 * GhostMetrics.current.rem }

/// A field's label: 0.875rem at weight 500, on a 1.25rem line on the Mac.
struct FieldLabel: View {
    let text: String

    var body: some View {
        Text(text).font(.geist(labelSize, weight: .medium)).foregroundStyle(Color.ghost.foreground)
            .frame(minHeight: macOr(1.25 * GhostMetrics.current.rem, 0), alignment: .leading)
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
            FieldLabel(text: label)
            control.multilineTextAlignment(.leading)
            if let hint { Text(hint).ghostMuted(hintSize).fixedSize(horizontal: false, vertical: true) }
            if let message { FieldMessage(text: message) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

struct FieldMessage: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle.fill").font(.geist(hintSize)).foregroundStyle(Color.ghost.destructive).fixedSize(horizontal: false, vertical: true)
    }
}

/// A phone has a menu beside the box instead of typing suggestions, because SwiftUI's are macOS only.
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

/// `--radius-md` of 0.4375rem less 2px, as the page has it at phone width. The Mac's bevel ignores it.
let pageButtonRadius: CGFloat = 5

/// The page's auto-fit grid of 11rem columns with a 1rem gap.
struct FieldGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        // The page's grid: 11rem columns with a 1rem gap (`.routine-trio`).
        let rem = GhostMetrics.current.rem
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 11 * rem), spacing: rem, alignment: .top)], alignment: .leading, spacing: rem, content: content)
    }
}

struct FormButtons: View {
    var canDelete: Bool
    var saving: Bool
    var canSave = true
    let delete: () -> Void
    let cancel: () -> Void
    let save: () -> Void

    var body: some View {
        HStack(spacing: 0.5 * GhostMetrics.current.rem) {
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

    /// A path or a cron line is typed as it is, so the phone keyboard must not capitalise it.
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

let serverZoneWords = "in the GhostShell server's time zone"

/// A phone makes each option a 44pt target, because the segmented control stays 31pt tall.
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

extension View {
    /// The page's line height on a list row's text, `size` being the page's at 16px a rem. The phone keeps Geist's own.
    func rowLine(_ size: CGFloat, _ lineHeight: CGFloat = 1.5) -> some View {
        ghostLeading(size * GhostMetrics.current.scale, macOr(lineHeight, 1.3))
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
            // The text asks for 16rem and wraps in whatever is left, as the page's `minmax(0, 1fr)` column does, so a long line never moves the controls.
            // The page's menu button is 2rem tall, so it sits level with the row's other button even when it is the only one.
            HStack(alignment: .top, spacing: GhostMetrics.current.rem) {
                info.frame(minWidth: 0, idealWidth: 16 * GhostMetrics.current.rem, maxWidth: .infinity, alignment: .leading)
                controls.frame(minHeight: 2 * GhostMetrics.current.rem)
            }
            VStack(alignment: .leading, spacing: 8) { info; controls }
        }
        #endif
    }
}
