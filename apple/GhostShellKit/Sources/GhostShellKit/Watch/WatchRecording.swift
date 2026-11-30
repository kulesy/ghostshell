import Foundation

// A recording crosses from the watch to the iPhone as a WatchConnectivity file, and its outcome crosses back as a user info. Neither names a session:
// the iPhone sends the words to the one inbox its owner chose there, so a watch that is wrong or old cannot pick where a recording goes.

/// The metadata that travels with a recording file. It holds only the recording's id.
public struct RecordingMeta: Codable, Equatable, Sendable {
    public static let recordingKind = "recording"

    public var version: Int
    public var kind: String
    public var id: String

    public init(id: String) { (version, kind, self.id) = (WatchRelay.version, Self.recordingKind, id) }

    /// The recording's id from a received file's metadata, in the one spelling a UUID has, or nil for anything else. The id is the only thing that names the file
    /// on the iPhone, so it passes through `UUID` and is rendered again instead of being used as it came.
    public static func id(from metadata: [String: Any]?) -> String? {
        guard let metadata, metadata.count == 1, let meta = WatchRelay.unpack(RecordingMeta.self, from: metadata),
              meta.version == WatchRelay.version, meta.kind == recordingKind else { return nil }
        return canonical(id: meta.id)
    }

    public static func canonical(id: String) -> String? { UUID(uuidString: id)?.uuidString }
}

/// The one session the owner chose on the iPhone to take the watch's recordings.
public struct RecordingInbox: Codable, Equatable, Sendable {
    public var id: String
    public var title: String

    public init(id: String, title: String) { (self.id, self.title) = (id, title) }
}

/// What the iPhone tells the watch, as an application context: the inbox, and whether the iPhone can turn speech into text.
public struct WatchContext: Codable, Equatable, Sendable {
    public var version: Int
    public var inbox: RecordingInbox?
    public var speechReady: Bool

    public init(inbox: RecordingInbox?, speechReady: Bool) { (version, self.inbox, self.speechReady) = (WatchRelay.version, inbox, speechReady) }
}

/// How the iPhone finished with a recording. After any of these the watch deletes its copy.
public struct RecordingResult: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Equatable, Sendable { case delivered, empty, failed }

    public var version: Int
    public var id: String
    public var outcome: Outcome
    /// The inbox's title, for a delivered recording.
    public var inbox: String?

    public init(id: String, outcome: Outcome, inbox: String? = nil) { (version, self.id, self.outcome, self.inbox) = (WatchRelay.version, id, outcome, inbox) }
}

/// What reaches the watch from the iPhone.
public enum RecordingEvent: Equatable, Sendable {
    case context(WatchContext)
    case result(RecordingResult)
    /// The file reached the iPhone.
    case transferred(id: String)
    /// The link to the iPhone is ready, so a recording still waiting to go can be sent.
    case activated
}

extension RecordingEvent {
    /// The iPhone's context from an application context dictionary, or nil for anything of another version or shape.
    public static func context(from message: [String: Any]) -> RecordingEvent? {
        WatchRelay.unpack(WatchContext.self, from: message).flatMap { $0.version == WatchRelay.version ? .context($0) : nil }
    }

    /// A result from a user info dictionary. Its id is rendered again from a UUID, since it names a file on the watch.
    public static func result(from message: [String: Any]) -> RecordingEvent? {
        guard var result = WatchRelay.unpack(RecordingResult.self, from: message), result.version == WatchRelay.version,
              let id = RecordingMeta.canonical(id: result.id) else { return nil }
        result.id = id
        return .result(result)
    }
}

/// Where recordings are kept on a device. The folder and each file are left out of backups, so audio never leaves the device through iCloud or Finder.
public enum RecordingFiles {
    public static func directory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try prepare(base.appendingPathComponent("Recordings", isDirectory: true))
    }

    static func prepare(_ directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        protect(directory)
        return directory
    }

    public static func url(for id: String, in directory: URL) -> URL { directory.appendingPathComponent("\(id).m4a") }

    /// Out of backups, and readable while the device is locked once it has been unlocked since it started, because a recording may be handled in the background.
    public static func protect(_ url: URL) {
        var item = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? item.setResourceValues(values)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
    }

    /// Deletes every recording file in `directory` whose id is not in `keeping`, such as one left by a launch that ended mid-recording.
    static func sweep(_ directory: URL, keeping: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where !keeping.contains(file.deletingPathExtension().lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }
}

/// The inbox the owner chose on the iPhone, kept between launches.
public struct WatchInboxStore: Sendable {
    private let store: any WatchStore
    private let key = "watchInbox"

    public init(store: any WatchStore) { self.store = store }

    public var inbox: RecordingInbox? { store.data(forKey: key).flatMap { try? JSONDecoder().decode(RecordingInbox.self, from: $0) } }

    public func set(_ inbox: RecordingInbox?) { store.save(inbox.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
}
