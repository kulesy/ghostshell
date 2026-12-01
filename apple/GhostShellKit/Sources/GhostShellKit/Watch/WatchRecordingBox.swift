import Foundation

/// A recording the watch has committed to the iPhone and keeps until the iPhone says it is done with it.
public struct KeptRecording: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var at: Date
    public var seconds: Int
    /// True once the file has reached the iPhone. Until then the watch can still take it back.
    public var transferred = false
}

/// The committed recordings on the watch: a small saved list and the audio in the Recordings folder. A recording is removed only on the iPhone's word, so a relaunch or a dead link keeps it.
public struct WatchRecordingBox: Sendable {
    /// More kept recordings than this push the oldest out, audio included.
    public static let limit = 10

    private let store: any WatchStore
    private let directory: URL
    private let key = "watchRecordings"

    public init(store: any WatchStore, directory: URL) {
        self.store = store
        self.directory = directory
    }

    /// Newest first.
    public var recordings: [KeptRecording] {
        (store.data(forKey: key).flatMap { try? JSONDecoder().decode([KeptRecording].self, from: $0) } ?? []).sorted { $0.at > $1.at }
    }

    public func url(for id: String) -> URL { RecordingFiles.url(for: id, in: directory) }

    public func keep(id: String, seconds: Int, now: Date = Date()) {
        let list = (recordings.filter { $0.id != id } + [KeptRecording(id: id, at: now, seconds: seconds)]).sorted { $0.at > $1.at }
        for dropped in list.dropFirst(Self.limit) { try? FileManager.default.removeItem(at: url(for: dropped.id)) }
        write(Array(list.prefix(Self.limit)))
    }

    public func markTransferred(_ id: String) {
        var list = recordings
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        list[index].transferred = true
        write(list)
    }

    /// Drops the entry and deletes the audio.
    public func remove(_ id: String) {
        write(recordings.filter { $0.id != id })
        try? FileManager.default.removeItem(at: url(for: id))
    }

    /// Deletes audio that is not a kept recording and not `except`, such as a file left by a launch that ended mid-recording.
    public func sweep(except current: String? = nil) {
        RecordingFiles.sweep(directory, keeping: Set(recordings.map(\.id) + [current].compactMap { $0 }))
    }

    private func write(_ list: [KeptRecording]) { store.save(list.isEmpty ? nil : try? JSONEncoder().encode(list), forKey: key) }
}
