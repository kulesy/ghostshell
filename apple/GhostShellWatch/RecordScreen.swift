import GhostShellKit
import SwiftUI

/// The page the app opens on. It is already recording when it shows, and says plainly when it cannot.
struct RecordScreen: View {
    @Environment(RecordingFlow.self) private var flow

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var content: some View {
        switch flow.screen {
        case .starting:
            ProgressView()
        case .recording(let since):
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 10, height: 10).accessibilityHidden(true)
                    Text("Recording").font(.headline)
                }
                Text(elapsed(since: since)).font(.system(.title3, design: .rounded)).monospacedDigit()
                Text("To \(flow.inboxTitle)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                Button("Done") { flow.done() }.buttonStyle(.borderedProminent).tint(.green)
                Button("Cancel") { flow.cancel() }.font(.footnote)
            }
            .accessibilityElement(children: .contain)
        case .countdown(let until):
            VStack(spacing: 6) {
                Text("Sending in \(secondsLeft(until: until))").font(.headline)
                Text("To \(flow.inboxTitle)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                Button("Undo") { flow.undo() }.buttonStyle(.borderedProminent)
            }
        case .noInbox:
            message("applewatch", "Choose an inbox on your iPhone: hold a session and tap Watch inbox.", color: .secondary)
        case .speechOff:
            message("waveform.slash", "Allow Speech Recognition for GhostShell on your iPhone, in Settings.", color: .orange)
        case .micRefused:
            message("mic.slash", "Turn on the microphone for GhostShell in Settings on your watch, under Privacy & Security.", color: .orange)
        case .inboxWaiting(let inbox):
            message("exclamationmark.bubble.fill", "\(inbox.title) needs you. Answer it first.", color: .orange) {
                NavigationLink(value: WatchRow(id: inbox.id, title: inbox.title, dot: .awaiting, line: "")) { Text("Open it") }
            }
        case .notice(let notice):
            noticeView(notice)
        case .ready:
            Button("Record") { Task { await flow.begin() } }.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private func noticeView(_ notice: RecordingFlow.Notice) -> some View {
        switch notice {
        case .sent(let inbox): message("checkmark.circle.fill", "Sent to \(inbox)", color: .green) { again }
        case .kept: message("iphone.slash", "Saved. Sends when your iPhone is back.", color: .orange) { again }
        case .empty: message("waveform", "No words heard.", color: .secondary) { again }
        case .unreadable: message("exclamationmark.triangle", "Your iPhone could not read that.", color: .orange) { again }
        case .cancelled: message("xmark.circle", "Cancelled. Nothing was sent.", color: .secondary) { again }
        case .couldNotRecord: message("mic.slash", "Could not start recording.", color: .orange) { again }
        }
    }

    private var again: some View {
        Button("Record again") { Task { await flow.begin() } }.buttonStyle(.borderedProminent)
    }

    private func message(_ symbol: String, _ words: String, color: Color, @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3).foregroundStyle(color).accessibilityHidden(true)
            Text(words).font(.footnote).multilineTextAlignment(.center)
            action()
        }
    }

    private func elapsed(since: Date) -> String {
        let seconds = max(0, Int(flow.now.timeIntervalSince(since)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func secondsLeft(until: Date) -> Int { max(0, Int(until.timeIntervalSince(flow.now).rounded(.up))) }
}
