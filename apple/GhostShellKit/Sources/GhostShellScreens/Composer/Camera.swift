#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// What the camera took. A video is a file in the temporary folder.
enum CameraShot {
    case photo(UIImage), video(URL)
}

/// The system camera for one picture, or with `video` one video too. It answers with nil on Cancel.
struct CameraPicker: UIViewControllerRepresentable {
    let video: Bool
    let done: @MainActor (CameraShot?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        // Every type the camera has, as Safari gives a file input with no accept list.
        let photos = [UTType.image.identifier]
        picker.mediaTypes = video ? (UIImagePickerController.availableMediaTypes(for: .camera) ?? photos) : photos
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: @MainActor (CameraShot?) -> Void

        init(done: @escaping @MainActor (CameraShot?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                // UIKit doesn't say how long its file lives, so it moves to one the app owns before the read, which happens later.
                let own = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(url.pathExtension)")
                return done(.video((try? FileManager.default.moveItem(at: url, to: own)) != nil ? own : url))
            }
            // A missing picture goes on as an empty one, which fails to encode and says so.
            done(.photo(info[.originalImage] as? UIImage ?? UIImage()))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

#if DEBUG
/// What `-GSCameraStub` answers for the camera permission, since a Simulator has no camera.
public enum CameraStub: String, Sendable { case granted, denied }

/// The fake camera in the system one's place. Use Photo answers with a picture drawn here, and Use Video with a stand-in file.
struct CameraStubScreen: View {
    let video: Bool
    let done: @MainActor (CameraShot?) -> Void

    var body: some View {
        VStack(spacing: 32) {
            Button("Use Photo") { done(.photo(Self.picture)) }
            if video { Button("Use Video") { done(.video(Self.clip)) } }
            Button("Cancel") { done(nil) }
        }
    }

    /// A QuickTime `ftyp` box alone, which is no picture, so it uploads as a file.
    private static var clip: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try? Data("\0\0\0\u{14}ftypqt  \0\0\u{2}\0qt  ".utf8).write(to: url)
        return url
    }

    private static var picture: UIImage {
        let size = CGSize(width: 200, height: 200)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
#endif
#endif
