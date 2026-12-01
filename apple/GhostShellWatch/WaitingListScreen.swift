import GhostShellKit
import SwiftUI

/// The sessions waiting on the owner, with the replies the watch is still holding on top.
struct WaitingListScreen: View {
    @Environment(WatchModel.self) private var model
    @Environment(RecordingFlow.self) private var flow

    var body: some View {
        List {
            if !model.kept.isEmpty {
                Section("Not sent") {
                    ForEach(model.kept) { reply in
                        NavigationLink(value: WatchRow(id: reply.sessionID, title: reply.title, dot: .awaiting, line: "")) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reply.title).font(.headline).lineLimit(1)
                                Text(reply.text).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
            }
            if !flow.kept.isEmpty {
                Section("Recordings") {
                    ForEach(flow.kept) { recording in KeptRecordingRow(recording: recording) { flow.discard(recording.id) } }
                }
            }
            switch model.list {
            case .loading:
                ProgressView().frame(maxWidth: .infinity)
            case .problem(let problem):
                ProblemView(problem: problem) { Task { await model.refreshList() } }
            case .loaded(let rows) where rows.isEmpty:
                Label("Nothing waiting", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            case .loaded(let rows):
                ForEach(rows) { row in
                    NavigationLink(value: row) { RowLabel(row: row) }
                }
            }
        }
        .navigationTitle("GhostShell")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A recording the watch still holds. Until the iPhone has the file it can be discarded, and after that only the iPhone can finish it.
private struct KeptRecordingRow: View {
    let recording: KeptRecording
    let discard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Recording \(String(format: "%d:%02d", recording.seconds / 60, recording.seconds % 60))").font(.headline)
            Text(recording.transferred ? "On your iPhone" : "Waiting for your iPhone")
                .font(.caption2).foregroundStyle(recording.transferred ? Color.secondary : Color.orange)
            if !recording.transferred { Button("Discard", role: .destructive, action: discard).font(.footnote) }
        }
    }
}

private struct RowLabel: View {
    let row: WatchRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title).font(.headline).lineLimit(2)
            HStack(spacing: 4) {
                Image(systemName: row.dot == .awaiting ? "exclamationmark.bubble.fill" : "checkmark.circle.fill")
                    .foregroundStyle(row.dot == .awaiting ? .orange : .green)
                Text(row.dot.words).fixedSize()
            }
            .font(.caption2)
            if !row.line.isEmpty { Text(row.line).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
        }
        .accessibilityElement(children: .combine)
    }
}
