import GhostShellKit
import SwiftUI

/// An audio file in the panel: play, scrub, and when the chat links more clips, a way to step through them.
struct AudioPane: View {
    let store: FilesStore
    let path: String
    /// Why the clip cannot be opened, drawn under the clip buttons in place of a player.
    var error: String?
    // Optional, so the panel still draws if the inspector does not inherit the chat's model.
    @Environment(ChatModel.self) private var model: ChatModel?
    #if os(macOS)
    @State private var overVolume = false
    #endif

    var body: some View {
        let player = store.player
        let clips = clipPaths
        let at = clips.count > 1 ? clips.firstIndex(of: path) : nil
        // The page's `.file-bar`: the player and the clip buttons in one padded block with a rule under it, then the clip list scrolling below.
        VStack(alignment: .leading, spacing: 0) {
            if error == nil || at != nil {
                VStack(alignment: .leading, spacing: 0.75 * fileRem) {
                    if error == nil { status(player) }
                    if let at { navRow(clips, at: at) }
                }
                .padding(0.75 * fileRem)
                Rule()
            }
            if let error { FileProblem(words: error) }
            if at != nil { clipList(clips) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func status(_ player: ClipPlayer) -> some View {
        switch store.media {
        case .failed(let words):
            note(words)
        case .loading, .none:
            // The page says the word and nothing else.
            Text("Loading").font(.geist(0.875 * fileRem, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground)
        default:
            if player.failed {
                note("GhostShell cannot play this file.")
            } else {
                controls(player)
            }
        }
    }

    /// The page's note under the player when a clip cannot play.
    private func note(_ words: String) -> some View {
        Text(verbatim: words).font(.geist(0.875 * fileRem, relativeTo: .subheadline)).foregroundStyle(Color.ghost.destructive)
            .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center)
    }

    #if os(macOS)
    private static let speeds: [Float] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    /// The page's native player (`<audio controls>`): one light pill holding pause, the time, the track, mute with a volume slider on hover, and a menu of playback speed and Download.
    private func controls(_ player: ClipPlayer) -> some View {
        HStack(spacing: 10) {
            Button { player.toggle() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16)).frame(width: 22, height: 22) }
                .buttonStyle(.plain).accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Text(verbatim: "\(ClipTime.text(player.elapsed)) / \(ClipTime.text(player.duration))")
                .font(.geist(14, relativeTo: .subheadline).monospacedDigit()).foregroundStyle(Color.ghost.foreground)
            ClipTrack(label: "Position", value: player.elapsed, total: player.duration) { player.seek(to: $0) }
            HStack(spacing: 10) {
                if overVolume {
                    ClipTrack(label: "Volume", value: player.muted ? 0 : Double(player.volume), total: 1) { player.setVolume(Float($0)) }.frame(width: 52)
                }
                Button { player.toggleMute() } label: { Image(systemName: player.muted || player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 16)).frame(width: 22, height: 22) }
                    .buttonStyle(.plain).accessibilityLabel(player.muted ? "Unmute" : "Mute")
            }
            .padding(.leading, 12)
            .contentShape(Rectangle())
            .onHover { overVolume = $0 }
            Menu {
                Menu("Playback speed") {
                    ForEach(Self.speeds, id: \.self) { speed in
                        Button { player.setRate(speed) } label: { Text(verbatim: speed == 1 ? "Normal" : "\(speed.formatted())x") }
                            .accessibilityAddTraits(player.rate == speed ? .isSelected : [])
                    }
                }
                Button("Download") { store.download() }
            } label: {
                Image(systemName: "ellipsis").rotationEffect(.degrees(90)).font(.system(size: 16, weight: .bold)).frame(width: 22, height: 22)
            }
            // A borderless menu drops the label's rotation, so the dots would lie flat.
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More options")
        }
        .foregroundStyle(Color.ghost.foreground)
        .padding(.horizontal, 16).frame(height: 54)
        .background(Self.pill, in: Capsule())
    }

    /// The ground Chromium gives its own player, #f1f3f4 and #373737.
    private static let pill = Color(light: .init(0.964, 0.003, 230), dark: .init(0.337))
    #else
    private func controls(_ player: ClipPlayer) -> some View {
        HStack(spacing: 10) {
            playButton(player)
            Slider(value: Binding(get: { player.elapsed }, set: { player.seek(to: $0) }), in: 0...max(player.duration, 0.01))
                .tint(Color.ghost.primary)
                .accessibilityLabel("Position")
            Text(verbatim: "\(ClipTime.text(player.elapsed)) / \(ClipTime.text(player.duration))")
                .font(.geist(14, relativeTo: .subheadline).monospacedDigit()).foregroundStyle(Color.ghost.mutedForeground)
        }
    }
    #endif

    #if os(iOS)
    private func playButton(_ player: ClipPlayer) -> some View {
        Button { player.toggle() } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").foregroundStyle(Color.ghost.primaryForeground).frame(width: 44, height: 44).background(Color.ghost.primary, in: Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(player.isPlaying ? "Pause" : "Play")
    }
    #endif

    private func navRow(_ clips: [String], at: Int) -> some View {
        HStack(spacing: 0.5 * fileRem) {
            Button("Previous") { store.open(path: clips[(at + clips.count - 1) % clips.count], line: nil, autoplay: true) }
                .buttonStyle(.ghost(.outline, size: Self.navSize))
            Text(verbatim: "\(at + 1) of \(clips.count)").font(.geist(0.875 * fileRem, relativeTo: .subheadline).monospacedDigit())
                .foregroundStyle(Color.ghost.mutedForeground).frame(maxWidth: .infinity)
            Button("Next") { store.open(path: clips[(at + 1) % clips.count], line: nil, autoplay: true) }
                .buttonStyle(.ghost(.outline, size: Self.navSize))
        }
    }

    #if os(macOS)
    private static let navSize = GhostButtonStyle.Size.compact
    #else
    private static let navSize = GhostButtonStyle.Size.regular
    #endif

    private func clipList(_ clips: [String]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(clips, id: \.self) { clip in
                        ClipRow(path: clip, current: clip == path) { store.open(path: clip, line: nil, autoplay: true) }
                    }
                }
                .padding(0.75 * fileRem)
            }
            // With no anchor the list moves only when the clip is out of sight.
            .onAppear { proxy.scrollTo(path) }
            .onChange(of: path) { proxy.scrollTo(path) }
        }
    }

    /// The clips the loaded chat links, once each, in the order its replies show them.
    private var clipPaths: [String] {
        guard let model else { return [] }
        let texts = model.rows.flatMap { row -> [ChatItem] in
            switch row {
            case .item(let item): [item]
            case .group(let group): group.rows
            }
        }
        let blocks = texts.compactMap { item -> [MDBlock]? in
            switch item.body {
            case .assistant(_, let text), .thinking(_, let text): model.blocks(key: item.key, text: text)
            default: nil
            }
        }
        return ChatFiles.clipPaths(in: blocks)
    }
}

/// The page's `.file-clip`: one clip of the chat, shaded when it is the open one or under the pointer.
private struct ClipRow: View {
    let path: String
    let current: Bool
    let open: () -> Void
    @State private var hovering = false

    private var shade: Color {
        if current { return Color.ghost.foreground.opacity(0.08) }
        return hovering ? Color.ghost.accent : .clear
    }

    var body: some View {
        Button(action: open) {
            Text(verbatim: (path as NSString).lastPathComponent)
                .font(.geist(0.875 * fileRem, weight: current ? .semibold : .regular, relativeTo: .body)).foregroundStyle(Color.ghost.foreground)
                .lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 0.75 * fileRem)
                .frame(maxWidth: .infinity, minHeight: (GhostMetrics.current.touch ? 2.75 : 2.25) * fileRem, alignment: .leading)
                .background(shade, in: RoundedRectangle(cornerRadius: GhostMetrics.current.md, style: .circular))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(path).onHover { hovering = $0 }
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

#if os(macOS)
/// The page player's thumbless track. A system slider always draws a thumb, so this draws the line and hands a slider to accessibility.
private struct ClipTrack: View {
    let label: String
    let value: Double
    let total: Double
    let set: (Double) -> Void

    private var range: ClosedRange<Double> { 0...max(total, 0.01) }

    var body: some View {
        GeometryReader { box in
            let width = max(box.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.ghost.foreground.opacity(0.65))
                Capsule().fill(Color.ghost.foreground).frame(width: width * min(max(value / range.upperBound, 0), 1))
            }
            .frame(height: 4).frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { set(min(max($0.location.x / width, 0), 1) * range.upperBound) })
        }
        .frame(height: 22)
        .focusable(interactions: .activate)
        .onMoveCommand { move in
            switch move {
            case .left, .down: set(max(value - range.upperBound / 20, 0))
            case .right, .up: set(min(value + range.upperBound / 20, range.upperBound))
            default: break
            }
        }
        .accessibilityRepresentation { Slider(value: Binding(get: { value }, set: set), in: range).accessibilityLabel(label) }
    }
}
#endif
