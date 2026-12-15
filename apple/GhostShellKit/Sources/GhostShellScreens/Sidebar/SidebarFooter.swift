import GhostShellKit
import SwiftUI

/// Under the list, as the page draws it: the unreachable line, the select bar while choosing, then Routines and Scheduled with the account menu.
struct SidebarFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise

    var body: some View {
        VStack(spacing: 0) {
            if model.hasLoaded, model.connection == .unreachable { UnreachableLine() }
            if let making = organise.making {
                Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1)
                OrganiseParentForm(making: making).id(making.ids)
            } else if state.editing { SidebarSelectBar() }
            // A phone's footer rides up on the keyboard, so it steps aside while a row is being named or it covers that row.
            if !GhostMetrics.current.touch || organise.naming?.inline != true {
                Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1)
                HStack(spacing: 0) {
                    footLink("Routines", page: "routines") { model.navigator.show(page: "routines") { RoutinesScreen() } }
                    if model.routines.features.scheduled {
                        footLink("Scheduled", page: "scheduled") { model.navigator.show(page: "scheduled") { ScheduledScreen() } }
                    }
                    Spacer(minLength: 0)
                    AccountMenu()
                }
                .padding(.horizontal, 4)
            }
        }
        .background(Color.ghost.sidebar)
        // The form belongs to the sessions chosen when it opened, so a different choice closes it.
        .onChange(of: state.selection) { if let making = organise.making, Set(making.ids) != state.selection { organise.cancelParent() } }
    }

    private func footLink(_ title: String, page: String, action: @escaping () -> Void) -> some View {
        let current = macOr(model.navigator.page == page, false)
        return Button(action: action) {
            Text(title)
                .font(.geist(GhostMetrics.current.footFont, weight: .medium, relativeTo: .body))
                .foregroundStyle(current ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted)
                .padding(.horizontal, 10)
                .frame(minHeight: GhostMetrics.current.foot)
                .background(current ? Color.ghost.sidebarAccent : .clear, in: GhostShape(GhostRadius.sm))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
    }
}

/// The circle-user button: Accounts, Passkeys, Settings, the notification switch and Sign out, which the Mac's toolbar held before.
private struct AccountMenu: View {
    @Environment(AppModel.self) private var model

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
            // A Mac borderless menu draws only its label's text and image, so a drawn PageIcon would leave no button.
            PageIconShape.circleUser.image().foregroundStyle(lit ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted).sidebarIconTouch()
            #else
            PageIcon(.circleUser).foregroundStyle(lit ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted).sidebarIconTouch()
            #endif
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // A menu opening upward from the footer is reversed by default, which would put Sign out on top.
        .menuOrder(.fixed)
        // The page lights the button while one of its panes is open, and says "Account" on hover.
        .background(lit ? Color.ghost.sidebarAccent : .clear, in: GhostShape(GhostRadius.sm))
        .help("Account")
        .accessibilityLabel("Account")
    }
}

/// The page's pick bar: how many are chosen, the Move menu when the server moves many at once, Archive, and a close button that leaves edit mode.
struct SidebarSelectBar: View {
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise

    var body: some View {
        let ids = organise.ordered(state.selection)
        Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1)
        HStack(spacing: 8) {
            Text("\(state.selection.count) selected").font(.geist(13, relativeTo: .footnote)).monospacedDigit().foregroundStyle(Color.ghost.sidebarForeground).padding(.leading, 6)
            Spacer(minLength: 4)
            if organise.features.many {
                Menu { SelectionMoveMenu(ids: ids) } label: {
                    HStack(spacing: 6) { PageIcon(.folderInput); Text("Move") }
                }
                .menuStyle(.button)
                .buttonStyle(.ghost(.outline, size: .compact))
                .menuIndicator(.hidden)
                // A menu opening upward from the bar is reversed by default, which would put Nest under above Move to.
                .menuOrder(.fixed)
                .disabled(ids.isEmpty)
            } else if organise.makesParent(ids) {
                Button { organise.startParent(ids) } label: {
                    HStack(spacing: 6) { PageIcon(.indentIncrease); Text("New parent") }
                }
                .buttonStyle(.ghost(.outline, size: .compact))
            }
            Button { organise.archiveMany(ids) } label: {
                HStack(spacing: 6) { PageIcon(.archive); Text("Archive") }
            }
            .buttonStyle(.ghost(.outline, size: .compact))
            .disabled(ids.isEmpty)
            Button { organise.clearSelection() } label: {
                PageIcon(.x)
            }
            .buttonStyle(.ghost(.ghost, size: .icon))
            .accessibilityLabel("Clear selection")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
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
