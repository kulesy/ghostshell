import GhostShellKit
import SwiftUI

/// Under the list, as the page draws it: the unreachable line, the select bar while choosing, then Routines and Scheduled with the account menu.
struct SidebarFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise

    private static let metrics = GhostMetrics.current

    var body: some View {
        VStack(spacing: 0) {
            if model.hasLoaded, model.connection == .unreachable { UnreachableLine() }
            if let making = organise.making {
                Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1)
                OrganiseParentForm(making: making).id(making.ids)
            } else if state.isPicking { SidebarSelectBar() }
            // A phone's footer rides up on the keyboard, so it steps aside while a row is being named or it covers that row.
            if !GhostMetrics.current.touch || organise.naming?.inline != true {
                Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1)
                HStack(spacing: Self.metrics.footGap) {
                    footLink("Routines", current: isRoutinesPage(model.navigator.page)) { model.navigator.show(page: "routines") { RoutinesScreen() } }
                    if model.routines.features.scheduled {
                        footLink("Scheduled", current: isScheduledPage(model.navigator.page)) { model.navigator.show(page: "scheduled") { ScheduledScreen() } }
                    }
                    Spacer(minLength: 0)
                    AccountMenu()
                }
                .padding(Self.metrics.footPadding)
            }
        }
        .background(Color.ghost.sidebar)
        // The form belongs to the sessions chosen when it opened, so a different choice closes it.
        .onChange(of: state.selection) { if let making = organise.making, Set(making.ids) != state.selection { organise.cancelParent() } }
    }

    private func footLink(_ title: String, current shown: Bool, action: @escaping () -> Void) -> some View {
        FootLink(title: title, current: macOr(shown, false), action: action)
    }
}

/// The page's ghost button hover, `.btn[data-variant="ghost"]` in `public/app.css`, which dark mixes to half the accent.
private func hoverFill(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color.ghost.accent.opacity(0.5) : Color.ghost.accent }

private struct FootLink: View {
    let title: String
    let current: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    private static let metrics = GhostMetrics.current

    var body: some View {
        let lit = hovering && !current
        Button(action: action) {
            // At the largest text sizes the words shrink, so they never break mid-word.
            Text(title).lineLimit(1).minimumScaleFactor(0.5).fixedSize(horizontal: !Self.metrics.touch, vertical: false)
                .font(.geist(Self.metrics.footFont, weight: .medium, relativeTo: .body))
                .foregroundStyle(current ? Color.ghost.sidebarForeground : lit ? Color.ghost.accentForeground : Color.ghost.sidebarMuted)
                .padding(.horizontal, Self.metrics.footInset)
                .frame(minHeight: Self.metrics.foot)
                .background(current ? Color.ghost.accent : lit ? hoverFill(colorScheme) : .clear, in: GhostShape(GhostRadius.sm))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// The circle-user button: Accounts, Passkeys, Settings, the notification switch and Sign out, which the Mac's toolbar held before.
private struct AccountMenu: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    /// The page marks the open pane's item and lights the button, as the Routines link does, so only the Mac, where the sidebar stays beside the pane, shows it.
    private func open(_ page: String) -> Bool { macOr(model.navigator.page == page, false) }

    var body: some View {
        let lit = open("accounts") || open("passkeys") || open("settings")
        Menu {
            // Only a server that has accounts lists the screen, as the page's menu does.
            if model.index?.features?.accounts == true {
                Button("Accounts", systemImage: "person.2") { model.navigator.show(page: "accounts") { AccountsScreen() } }
                    .accessibilityAddTraits(open("accounts") ? .isSelected : [])
            }
            Button { model.navigator.show(page: "passkeys") { PasskeysScreen() } } label: { Label("Passkeys", page: .keyRound) }
                .accessibilityAddTraits(open("passkeys") ? .isSelected : [])
            // Only a server that has the setting offers it, as the page's menu does.
            if model.index?.features?.sendReach == true {
                Button("Settings", systemImage: "slider.horizontal.3") { model.navigator.show(page: "settings") { SettingsScreen() } }
                    .accessibilityAddTraits(open("settings") ? .isSelected : [])
            }
            NotificationToggle()
            Divider()
            Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") { Task { await model.signOut() } }
        } label: {
            #if os(macOS)
            // An open pane's light wins over hover, as the footer links' current state does.
            PageIcon(.circleUser, size: GhostMetrics.current.rem).foregroundStyle(lit ? Color.ghost.sidebarForeground : hovering ? Color.ghost.accentForeground : Color.ghost.sidebarMuted)
            #else
            PageIcon(.circleUser).foregroundStyle(lit ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted).sidebarIconTouch()
            #endif
        }
        #if os(macOS)
        // A Mac borderless menu ignores its label's frame and colour, which put the icon too near the edge.
        .menuStyle(.button)
        .buttonStyle(.ghost(.ghost, size: .icon)).fixedSize()
        .background(hovering && !lit ? hoverFill(colorScheme) : .clear, in: GhostShape(GhostRadius.md))
        .onHover { hovering = $0 }
        #else
        .menuStyle(.borderlessButton)
        #endif
        .menuIndicator(.hidden)
        // A menu opening upward from the footer is reversed by default, which would put Sign out on top.
        .menuOrder(.fixed)
        // The page lights the button while one of its panes is open, and says "Account" on hover.
        .background(lit ? Color.ghost.sidebarAccent : .clear, in: GhostShape(GhostRadius.sm))
        .help("Account")
        .accessibilityLabel("Account")
    }
}

/// The page's pick bar: how many are chosen, the Move menu when the server moves many at once, Archive, and a close button that leaves edit mode or the Mac's pick.
struct SidebarSelectBar: View {
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise

    var body: some View {
        let ids = organise.ordered(state.selection)
        let (k, icon) = (GhostMetrics.current.scale, GhostMetrics.current.rem)
        Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1)
        HStack(spacing: 8 * k) {
            Text("\(state.selection.count) selected").font(.geist(13 * k, relativeTo: .footnote)).monospacedDigit().foregroundStyle(Color.ghost.sidebarForeground).padding(.leading, 4 * k)
            Spacer(minLength: 4)
            if organise.features.many {
                Menu { SelectionMoveMenu(ids: ids) } label: {
                    HStack(spacing: 6 * k) { PageIcon(.folderInput, size: icon); Text("Move") }
                }
                .menuStyle(.button)
                .buttonStyle(.ghost(.outline, size: .compact))
                .menuIndicator(.hidden)
                // A menu opening upward from the bar is reversed by default, which would put Nest under above Move to.
                .menuOrder(.fixed)
                .disabled(ids.isEmpty)
                .environment(\.findAnchor, .bar)
                #if os(macOS)
                .findPopover(.bar, organise)
                #endif
            } else if organise.makesParent(ids) {
                Button { organise.startParent(ids) } label: {
                    HStack(spacing: 6 * k) { PageIcon(.indentIncrease, size: icon); Text("New parent") }
                }
                .buttonStyle(.ghost(.outline, size: .compact))
            }
            Button { organise.archiveMany(ids) } label: {
                HStack(spacing: 6 * k) { PageIcon(.archive, size: icon); Text("Archive") }
            }
            .buttonStyle(.ghost(.outline, size: .compact))
            .disabled(ids.isEmpty)
            Button { organise.clearSelection() } label: {
                PageIcon(.x, size: icon)
            }
            .buttonStyle(.ghost(.ghost, size: .icon))
            .accessibilityLabel("Clear selection")
        }
        .padding(.horizontal, 8 * k)
        // A phone's button already takes 44pt, which holds the page's 6pt above and below it.
        .padding(.vertical, GhostMetrics.current.touch ? 0 : 6 * k)
    }
}

struct UnreachableLine: View {
    var body: some View {
        Text("Can't reach the server. Trying again.")
            .font(.footnote)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
    }
}
