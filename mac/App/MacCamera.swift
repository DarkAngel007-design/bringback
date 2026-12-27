@preconcurrency import AVFoundation

/// Takes one photo with the camera of this Mac. The green light is on for as long as that takes.
actor MacCamera {
    enum Trouble: Error { case notAllowed, noCamera, noPhoto }

    func photo() async throws -> Data {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw Trouble.notAllowed }
        guard let camera = AVCaptureDevice.default(for: .video) else { throw Trouble.noCamera }
        let session = AVCaptureSession()
        let output = AVCapturePhotoOutput()
        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Trouble.noCamera }
        session.addInput(input)
        session.addOutput(output)
        session.startRunning()
        defer { session.stopRunning() }
        // The first pictures are dark, until the camera has got used to the light.
        try await Task.sleep(for: .milliseconds(1200))
        let taker = PhotoTaker()
        return try await withCheckedThrowingContinuation { continuation in
            taker.done = { continuation.resume(with: $0) }
            output.capturePhoto(
                with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: taker
            )
        }
    }
}

private final class PhotoTaker: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    /// Set once before the photo is taken, and called once.
    var done: (@Sendable (Result<Data, Error>) -> Void)?

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let data = photo.fileDataRepresentation(), error == nil {
            done?(.success(data))
        } else {
            done?(.failure(error ?? MacCamera.Trouble.noPhoto))
        }
        done = nil
    }
}
