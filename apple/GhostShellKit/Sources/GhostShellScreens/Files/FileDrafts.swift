import CryptoKit
import Foundation
import GhostShellKit
import Observation

/// Text a person edited and did not save.
struct FileDraft: Codable, Equatable, Sendable {
    var text: String
    /// The file's `version` when the text was read, so a draft of an older file starts in conflict.
    var base: String
}

/// Unsaved text kept for the next time the file opens, in a private folder on this device so it also survives a quit (the page's localStorage).
/// Keyed by server, chat and path, so a draft cannot reach another chat's file. Keystrokes change memory only, and the disk follows 400 ms later.
@MainActor
enum FileDrafts {
    typealias Draft = FileDraft

    /// Read by the file panel, so its hint appears when a write fails.
    @Observable @MainActor
    final class Ledger { var lost: Set<String> = [] }

    private static let ledger = Ledger()
    /// Keys whose latest write to disk failed, so the text lives in memory only.
    static var lost: Set<String> { ledger.lost }

    private static var folder = DraftFolder(url: DraftFolder.standard)
    private static var pending: [String: Draft] = [:]
    private static var order: [String] = []
    private static var timer: Task<Void, Never>?

    /// Points the drafts at a folder of their own, which tests and shot runs use so they never touch the real one. Nil goes back to the real one.
    static func bind(_ url: URL?) {
        timer?.cancel()
        pending = [:]
        order = []
        ledger.lost = []
        folder = DraftFolder(url: url ?? DraftFolder.standard)
    }

    static func key(_ address: ServerAddress, sessionID: String, path: String) -> String { "\(address.key)\0\(sessionID)\0\(path)" }

    static func read(_ key: String) -> Draft? { pending[key] ?? folder.read(key) }

    static func write(_ key: String, _ draft: Draft?) {
        order.removeAll { $0 == key }
        guard let draft else {
            pending[key] = nil
            if ledger.lost.contains(key) { ledger.lost.remove(key) }
            folder.delete(key)
            return
        }
        pending[key] = draft
        order.append(key)
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { commit() }
        }
    }

    /// Writes what is waiting now and returns when it is on disk: on leaving the file, on starting a save, when the app goes inactive and on quit.
    static func flush() {
        timer?.cancel()
        let batch = take()
        // Called with an empty batch too, because it also waits for a write the timer already started.
        settle(batch.map(\.key), failed: folder.writeNow(batch))
    }

    /// Sign-out: every draft goes, on disk too, and a write still waiting is dropped.
    static func forgetAll() {
        timer?.cancel()
        pending = [:]
        order = []
        ledger.lost = []
        folder.removeAll()
    }

    static func commit() {
        let batch = take()
        guard !batch.isEmpty else { return }
        let keys = batch.map(\.key)
        folder.write(batch) { failed in Task { @MainActor in settle(keys, failed: failed) } }
    }

    private static func take() -> [(key: String, draft: Draft)] {
        let batch = order.compactMap { key in pending[key].map { (key: key, draft: $0) } }
        pending = [:]
        if order.count > DraftFolder.limit { order.removeFirst(order.count - DraftFolder.limit) }
        return batch
    }

    // A draft deleted while its write ran is no longer in `order`, so a late answer cannot mark it lost.
    private static func settle(_ keys: [String], failed: Set<String>) {
        for key in keys where order.contains(key) {
            if failed.contains(key) { ledger.lost.insert(key) } else if ledger.lost.contains(key) { ledger.lost.remove(key) }
        }
    }
}

/// The drafts folder. Each draft is a file named by the SHA-256 of its key, never by a path, and every touch runs on one serial queue, so a write
/// queued earlier cannot land after a later write or a delete.
final class DraftFolder: @unchecked Sendable {
    static let limit = 40
    // A draft is at most 1 MB, so a bigger file is not one of ours.
    private static let largest = 8_000_000
    static let standard = URL.applicationSupportDirectory.appending(path: "GhostShell/Drafts", directoryHint: .isDirectory)

    private let url: URL
    private let queue = DispatchQueue(label: "ghostshell.file-drafts", qos: .utility)
    // Only the queue touches these. `ranked` gives each draft file its turn, so the oldest go first when there are more than the limit.
    private var ranked: [String: Int] = [:]
    private var loaded = false
    private var counter = 0

    init(url: URL) { self.url = url }

    func write(_ items: [(key: String, draft: FileDraft)], then done: @escaping @Sendable (Set<String>) -> Void) {
        queue.async { done(self.store(items)) }
    }

    func writeNow(_ items: [(key: String, draft: FileDraft)]) -> Set<String> { queue.sync { store(items) } }

    func read(_ key: String) -> FileDraft? {
        queue.sync { () -> FileDraft? in
            let file = fileURL(Self.name(key))
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.largest,
                  let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(FileDraft.self, from: data)
        }
    }

    func delete(_ key: String) {
        queue.sync {
            let name = Self.name(key)
            try? FileManager.default.removeItem(at: fileURL(name))
            ranked[name] = nil
        }
    }

    func removeAll() {
        queue.sync {
            let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            for file in files { try? FileManager.default.removeItem(at: file) }
            ranked = [:]
            loaded = true
        }
    }

    private static func name(_ key: String) -> String { SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() }

    private func fileURL(_ name: String) -> URL { url.appendingPathComponent(name + ".draft") }

    private func store(_ items: [(key: String, draft: FileDraft)]) -> Set<String> {
        guard !items.isEmpty else { return [] }
        var failed: Set<String> = []
        do { try prepare() } catch { return Set(items.map(\.key)) }
        load()
        for item in items {
            do {
                try put(item.draft, as: Self.name(item.key))
            } catch {
                failed.insert(item.key)
            }
        }
        prune()
        return failed
    }

    private func prepare() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        RecordingFiles.protect(url)
    }

    // The mode is set on the scratch file before it is renamed over the draft, so the draft is never readable by others, not even for a moment.
    private func put(_ draft: FileDraft, as name: String) throws {
        let manager = FileManager.default
        let scratch = url.appendingPathComponent(name + ".tmp")
        try? manager.removeItem(at: scratch)
        guard manager.createFile(atPath: scratch.path, contents: try JSONEncoder().encode(draft), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        RecordingFiles.protect(scratch)
        guard rename(scratch.path, fileURL(name).path) == 0 else {
            try? manager.removeItem(at: scratch)
            throw CocoaError(.fileWriteUnknown)
        }
        counter += 1
        ranked[name] = counter
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var found: [(name: String, date: Date)] = []
        for file in files {
            if file.pathExtension == "tmp" { try? FileManager.default.removeItem(at: file) }
            guard file.pathExtension == "draft" else { continue }
            found.append((file.deletingPathExtension().lastPathComponent, (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast))
        }
        for (position, entry) in found.sorted(by: { $0.date < $1.date }).enumerated() { ranked[entry.name] = position + 1 }
        counter = found.count
    }

    private func prune() {
        for (name, _) in ranked.sorted(by: { $0.value < $1.value }).prefix(max(0, ranked.count - Self.limit)) {
            try? FileManager.default.removeItem(at: fileURL(name))
            ranked[name] = nil
        }
    }
}
