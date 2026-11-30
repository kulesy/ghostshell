import Foundation

/// The recordings the iPhone has received and not yet finished with. A file is moved in the moment it arrives, because WatchConnectivity deletes it when the delegate returns.
public final class RecordingQueue: @unchecked Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var id: String
        public var at: Date
        /// How many times the recogniser failed on this file.
        public var failures = 0
    }

    public enum Adoption: Equatable, Sendable { case queued, duplicate, refused }

    /// More waiting recordings than this are refused, so a stuck inbox cannot fill the iPhone.
    public static let limit = 30

    private let directory: URL
    private let store: any WatchStore
    private let lock = NSLock()
    private let key = "watchRecordingQueue"

    public init(directory: URL, store: any WatchStore) {
        self.directory = directory
        self.store = store
    }

    /// Oldest first.
    public var entries: [Entry] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    public func url(for id: String) -> URL { RecordingFiles.url(for: id, in: directory) }

    /// Moves `incoming` to `<id>.m4a` in the folder and queues it. `id` must already have passed `RecordingMeta.id(from:)`, since it names the file.
    public func adopt(_ incoming: URL, id: String, now: Date = Date()) -> Adoption {
        lock.lock(); defer { lock.unlock() }
        var list = read()
        if list.contains(where: { $0.id == id }) { return .duplicate }
        let size = (try? FileManager.default.attributesOfItem(atPath: incoming.path)[.size] as? NSNumber)?.intValue ?? 0
        guard list.count < Self.limit, size > 0, size <= WatchRelay.maxRecordingBytes else { return .refused }
        let target = url(for: id)
        do {
            _ = try RecordingFiles.prepare(directory)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: incoming, to: target)
        } catch {
            return .refused
        }
        RecordingFiles.protect(target)
        list.append(Entry(id: id, at: now))
        write(list)
        return .queued
    }

    /// Counts a failed try on the file and returns how many there have been.
    public func noteFailure(_ id: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        var list = read()
        guard let index = list.firstIndex(where: { $0.id == id }) else { return 0 }
        list[index].failures += 1
        write(list)
        return list[index].failures
    }

    /// Drops the entry and deletes the audio.
    public func finish(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        write(read().filter { $0.id != id })
        try? FileManager.default.removeItem(at: url(for: id))
    }

    /// Deletes audio that no entry names.
    public func sweep() {
        lock.lock(); defer { lock.unlock() }
        RecordingFiles.sweep(directory, keeping: Set(read().map(\.id)))
    }

    private func read() -> [Entry] { store.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? [] }
    private func write(_ list: [Entry]) { store.save(list.isEmpty ? nil : try? JSONEncoder().encode(list), forKey: key) }
}
