#if DEBUG
import GhostShellKit
import GhostShellScreens
import SwiftUI

/// Hooks for the scripted test run, compiled into Debug builds only. A Release build has none of this, and `apple/scripts/iphone.mjs` checks that.
/// They are read from the launch arguments and match the Mac app's names: -GSKeychainService, -GSAddress, -GSDefaultsSuite, -GSAppearance (light or dark).
enum DebugHooks {
    static var colorScheme: ColorScheme? {
        switch UserDefaults.standard.string(forKey: "GSAppearance") {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    @MainActor static func makeModel() -> AppModel {
        let args = UserDefaults.standard
        // A UI test run always passes this. The Simulator plays a clip through the Mac's speakers (https://github.com/kulesy/ghostshell/issues/127). It also stills spinners and clocks so the iOS 27 runner is not left waiting on them (https://github.com/kulesy/ghostshell/issues/148).
        if ProcessInfo.processInfo.arguments.contains("-GSKeychainService") { ClipSound.silent = true; LiveMotion.still = true }
        let store: TokenStore = args.string(forKey: "GSKeychainService").map { KeychainTokenStore(service: $0) } ?? KeychainTokenStore()
        let defaults = args.string(forKey: "GSDefaultsSuite").flatMap { UserDefaults(suiteName: $0) } ?? .standard
        if let folder = args.string(forKey: "GSAttachDir") { AttachWatcher.start(folder: URL(fileURLWithPath: folder)) }
        // A drag test keeps the drags `still` turns off, and reads what the app heard of each one from `drag-log.txt` in the attach folder.
        if ProcessInfo.processInfo.arguments.contains("-GSLiveDrags") {
            LiveMotion.drags = true
            if let folder = args.string(forKey: "GSAttachDir") {
                var lines: [String] = []
                LiveMotion.dragLog = { line in
                    lines.append(String(format: "%.1f %@", ProcessInfo.processInfo.systemUptime, line))
                    try? lines.joined(separator: "\n").write(toFile: folder + "/drag-log.txt", atomically: true, encoding: .utf8)
                }
            }
        }
        let drafts = args.string(forKey: "GSDefaultsSuite").map { FileManager.default.temporaryDirectory.appending(path: "\($0).drafts", directoryHint: .isDirectory) }
        let model = AppModel(store: store, defaults: defaults, address: args.string(forKey: "GSAddress"), draftsFolder: drafts)
        // Stands in for the system sheet, which a Simulator without an entitled team cannot show, and lets any address through the domain check.
        if ProcessInfo.processInfo.arguments.contains("-GSPasskeyStub") { model.passkeySupport = PasskeySupport(ceremony: StubPasskeyCeremony(), domain: nil) }
        // Stands in for the camera, which a Simulator does not have, and for the answer to its permission sheet.
        if let answer = args.string(forKey: "GSCameraStub") { model.cameraStub = CameraStub(rawValue: answer) }
        return model
    }
}

/// Fixed answers for `-GSPasskeyStub`. The UI tests look for these bytes in what the app sends the stub server (base64url of the text).
struct StubPasskeyCeremony: PasskeyCeremony {
    func assert(challenge: Data, rpId: String) async throws -> PasskeyAssertion {
        PasskeyAssertion(credentialID: Data("stub-credential".utf8), clientDataJSON: Data("stub-client-data".utf8), authenticatorData: Data("stub-authenticator".utf8),
                         signature: Data("stub-signature".utf8), userHandle: Data("stub-user".utf8))
    }

    func register(challenge: Data, rpId: String, name: String, userID: Data, excluding: [Data]) async throws -> PasskeyRegistration {
        PasskeyRegistration(credentialID: Data("stub-new-credential".utf8), clientDataJSON: Data("stub-new-client-data".utf8), attestationObject: Data("stub-attestation".utf8))
    }
}

/// The Files sheet is empty on a fresh Simulator, and a test can't put a file into it. With `-GSAttachDir <folder>` a test writes `attach.txt` holding
/// `<number> <file path>` there, and the composer attaches that file as if the sheet had returned it. The Photos picker is driven for real.
/// No test can hold a drag over a row either, so `drag.txt` holding `<number> <state>` in the same folder puts the list into one of `debugDrag`'s states.
/// `mark.txt` holding `<number> prediction <words>` or `<number> composing <words>` puts the words in the box as marked text, as the keyboard's inline prediction or an input method would.
@MainActor
enum AttachWatcher {
    private static var handled: [String: String] = [:]
    private static var timer: Timer?

    static func start(folder: URL) {
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                for (file, name) in [("attach.txt", "GSDebugAttach"), ("drag.txt", "GSDebugDrag"), ("mark.txt", "GSDebugMark")] {
                    guard let request = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
                          request != handled[file], let space = request.firstIndex(of: " ") else { continue }
                    handled[file] = request
                    NotificationCenter.default.post(name: Notification.Name(name), object: String(request[request.index(after: space)...]))
                }
            }
        }
    }
}
#endif
