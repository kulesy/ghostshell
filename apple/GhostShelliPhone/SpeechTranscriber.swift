import Foundation
import GhostShellKit
import Speech

/// Turns a recording into words with the iPhone's own recogniser. Every request sets `requiresOnDeviceRecognition`, and a device that cannot do that holds the recording
/// instead, so audio never goes to a speech server.
struct SpeechTranscriber: RecordingTranscriber {
    /// A recording that has not finished after this long counts as a failure.
    var timeout: Duration = .seconds(120)

    var isReady: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && SFSpeechRecognizer()?.supportsOnDeviceRecognition == true
    }

    /// Shows the system prompt the first time, and answers whether speech is allowed.
    @discardableResult
    static func askPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    func transcribe(_ file: URL) async throws -> String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw RecordingHold.speechNotAllowed }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw RecordingHold.onDeviceUnsupported }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let job = Job()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                job.begin(continuation)
                job.attach(recognizer.recognitionTask(with: request) { [job] result, error in
                    if let result, result.isFinal {
                        job.finish(.success(result.bestTranscription.formattedString))
                    } else if let error {
                        // 1110 is the recogniser saying it heard no speech, which is an empty recording and not a failure.
                        let code = error as NSError
                        job.finish(code.domain == "kAFAssistantErrorDomain" && code.code == 1110 ? .success("") : .failure(error))
                    }
                })
                Task { [job, timeout] in
                    try? await Task.sleep(for: timeout)
                    job.finish(.failure(CancellationError()))
                }
            }
        } onCancel: {
            job.finish(.failure(CancellationError()))
        }
    }

    /// Settles the continuation once, however many of the result, the timeout and a cancel arrive, and stops the recogniser when it settles.
    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String, Error>?
        private var task: SFSpeechRecognitionTask?
        private var settled = false

        /// A cancel that landed before this point settled the job already, so the continuation is ended here.
        func begin(_ continuation: CheckedContinuation<String, Error>) {
            lock.lock()
            let early = settled
            if !early { self.continuation = continuation }
            lock.unlock()
            if early { continuation.resume(throwing: CancellationError()) }
        }

        func attach(_ task: SFSpeechRecognitionTask) {
            lock.lock()
            let early = settled
            if !early { self.task = task }
            lock.unlock()
            if early { task.cancel() }
        }

        func finish(_ result: Result<String, Error>) {
            lock.lock()
            let wait = settled ? nil : continuation
            let task = self.task
            settled = true
            (continuation, self.task) = (nil, nil)
            lock.unlock()
            guard let wait else { return }
            task?.cancel()
            wait.resume(with: result)
        }
    }
}
