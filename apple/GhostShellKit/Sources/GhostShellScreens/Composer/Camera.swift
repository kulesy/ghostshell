#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The system camera for one picture. It answers with nil on Cancel.
struct CameraPicker: UIViewControllerRepresentable {
    let done: @MainActor (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: @MainActor (UIImage?) -> Void

        init(done: @escaping @MainActor (UIImage?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            // A missing picture goes on as an empty one, which fails to encode and says so.
            done(info[.originalImage] as? UIImage ?? UIImage())
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

#if DEBUG
/// What `-GSCameraStub` answers for the camera permission, since a Simulator has no camera.
public enum CameraStub: String, Sendable { case granted, denied }

/// The fake camera in the system one's place. Use Photo answers with a picture drawn here.
struct CameraStubScreen: View {
    let done: @MainActor (UIImage?) -> Void

    var body: some View {
        VStack(spacing: 32) {
            Button("Use Photo") { done(Self.picture) }
            Button("Cancel") { done(nil) }
        }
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
