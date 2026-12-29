import SwiftUI

extension View {
    /// The page's ground and an inline title under the back link, for a screen that draws its own rows.
    func ghostScreen() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline).background(Color.ghost.background)
        #else
        background(Color.ghost.background)
        #endif
    }

    /// A plain list on the page's ground, so its rows read as flat rows split by 1px rules.
    func ghostList() -> some View {
        listStyle(.plain).scrollContentBackground(.hidden).ghostScreen()
    }

    /// One flat row of a `ghostList`: the page's 14pt above and below, 16pt at the sides, and the border colour for its rule.
    func ghostRow() -> some View {
        listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Color.ghost.border)
    }

    /// The page's line height over a Geist size, drawn as leading plus half of it above and below, as CSS does. Geist's own line is about 1.3 of its size, so a height at or under that adds nothing.
    func ghostLeading(_ size: CGFloat, _ lineHeight: CGFloat = 1.5) -> some View {
        let extra = max(0, size * (lineHeight - 1.3))
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }

    /// The page's line height, in `rem`, over a font size in `rem`. A phone keeps the system's.
    func cardLine(_ size: CGFloat, _ height: CGFloat) -> some View {
        #if os(macOS)
        ghostLeading(size * GhostMetrics.current.rem, height / size)
        #else
        self
        #endif
    }

    /// The page's muted 14pt secondary line.
    func ghostMuted(_ size: CGFloat = 14) -> some View {
        font(.geist(size)).foregroundStyle(Color.ghost.mutedForeground)
    }
}

/// A screen's flat rows split by 1px rules. A phone keeps the system list. A Mac draws a scroll view of rows, because a `List` in the detail pane
/// made the window drop the sidebar's header and footer (https://github.com/kulesy/ghostshell/issues/229).
struct GhostRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    /// The server's warning. The Mac scrolls it with the rows and tops them with a rule, as the page does. A phone's screen pins it instead.
    var problem: String?
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        #if os(macOS)
        let rem = GhostMetrics.current.rem
        ScrollView {
            LazyVStack(spacing: 0) {
                if let problem { ProblemBanner(text: problem).padding(.bottom, rem); Rule() }
                ForEach(items) { item in
                    row(item).padding(.top, problem == nil && item.id == items.first?.id ? 0 : 0.85 * rem).padding(.bottom, 0.85 * rem).frame(maxWidth: .infinity, alignment: .leading)
                    Rule()
                }
            }
            .frame(maxWidth: 46 * rem)
            .padding(.horizontal, rem).padding(.top, 1.25 * rem).padding(.bottom, 1.5 * rem)
            .frame(maxWidth: .infinity)
        }
        .ghostScreen()
        #else
        List(items) { row($0).ghostRow() }.ghostList()
        #endif
    }
}

/// The page's body size: 16pt on a phone, where Safari zooms a smaller input, and the 14px the page draws at desktop width on the Mac.
#if os(iOS)
let ghostBodySize: CGFloat = 16
#else
let ghostBodySize: CGFloat = 14
#endif

/// A look the Mac takes from the page while the phone keeps the one it shipped with.
func macOr<T>(_ mac: @autoclosure () -> T, _ phone: @autoclosure () -> T) -> T {
    #if os(macOS)
    mac()
    #else
    phone()
    #endif
}

extension View {
    /// The page's `.routines-body` column for a screen with no rows: 1.25rem above, 1rem at the sides and centred at `width` rem (46 for a list, 40 for a form, 50 for Chips). A phone keeps 16pt around it.
    func emptyColumn(width: CGFloat = 46) -> some View {
        let rem = GhostMetrics.current.rem
        return frame(maxWidth: macOr(width * rem, .infinity), alignment: .leading)
            .padding(.horizontal, rem)
            .padding(.top, macOr(1.25 * rem, 16))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: macOr(.top, .topLeading))
    }
}

/// The page's empty state: a title, a muted paragraph and an action, left aligned between two 1px rules.
struct FlatEmpty<Action: View>: View {
    let title: String
    let text: String
    var width: CGFloat = 46
    @ViewBuilder var action: Action

    var body: some View {
        let rem = GhostMetrics.current.rem
        VStack(alignment: .leading, spacing: 0) {
            Rule()
            VStack(alignment: .leading, spacing: 0.5 * rem) {
                Text(title).font(.geist(rem)).foregroundStyle(Color.ghost.foreground).rowLine(16)
                Text(text).ghostMuted(rem).rowLine(16).fixedSize(horizontal: false, vertical: true)
                action
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, macOr(0.85 * rem, 14))
            Rule()
        }
        .emptyColumn(width: width)
    }
}

private let inputShape = GhostShape(GhostRadius.sm)
/// Clear in light and 30% of `--input` in dark, as the page's `.input`.
private let inputFill = Color(light: .init(0.972, alpha: 0), dark: .init(0.96, alpha: 0.18 * 0.3))

#if os(iOS)
private let inputHeight: CGFloat = 44
#else
private let inputHeight: CGFloat = 36
#endif

extension View {
    /// The page's input box: its fill and a 1px border, which turns destructive when the field has a message.
    func ghostBox(invalid: Bool = false) -> some View {
        background(inputFill, in: inputShape)
            .overlay { inputShape.strokeBorder(invalid ? Color.ghost.destructive : Color.ghost.input, lineWidth: 1) }
    }

    /// A one-line input as the page draws it: 16pt text (14pt on the Mac), 12pt at the sides, boxed. Geist Mono for a folder or a schedule.
    /// It sizes in rem, so the box follows the page's 15pt rem on the Mac.
    func ghostInput(mono: Bool = false, invalid: Bool = false) -> some View {
        let scale = GhostMetrics.current.scale
        return font(mono ? .geistMono(ghostBodySize * scale) : .geist(ghostBodySize * scale))
            .foregroundStyle(Color.ghost.foreground)
            .textFieldStyle(.plain)
            .fieldSurface(Color.ghost.card)
            .padding(.horizontal, 12 * scale)
            .frame(minHeight: inputHeight * scale)
            .ghostBox(invalid: invalid)
    }
}

extension View {
    /// 14 rows at a line height of 1.5, as the page's `rows="14"`.
    func ghostEditor(invalid: Bool = false) -> some View {
        let scale = GhostMetrics.current.scale
        let size = ghostBodySize * scale
        return font(.geist(size))
            .foregroundStyle(Color.ghost.foreground)
            .lineSpacing(macOr(size * 0.2, 0))
            .frame(minHeight: 14 * 1.5 * size)
            .scrollContentBackground(.hidden)
            .padding(.vertical, 8 * scale)
            // The Mac's text view insets its own text by 5pt, which leaves the rest of the page's 0.75rem.
            .padding(.horizontal, macOr(12 * scale - 5, 8))
            .ghostBox(invalid: invalid)
    }
}

/// How wide a phone lets a form's column grow.
let phoneFormWidth: CGFloat = 576

/// A screen's one column of fields on the page ground, 20pt apart unless told otherwise, as the page lays a form out.
struct FlatForm<Content: View>: View {
    var spacing: CGFloat = 20
    var maxWidth: CGFloat = phoneFormWidth
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
                .frame(maxWidth: maxWidth, alignment: .leading)
                // The page's column is `margin-inline: auto`, so a wide window centres it. A phone is narrower than the column, so it fills the width either way.
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollDismissesKeyboard(.interactively)
        .ghostScreen()
    }
}
