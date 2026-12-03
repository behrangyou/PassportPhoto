import SwiftUI
import AVFoundation
import Vision

// MARK: - Camera model (capture + live face validation)

final class CameraModel: NSObject, ObservableObject,
                         AVCaptureVideoDataOutputSampleBufferDelegate,
                         AVCapturePhotoCaptureDelegate {

    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let visionQueue = DispatchQueue(label: "camera.vision")
    private var currentInput: AVCaptureDeviceInput?
    private var position: AVCaptureDevice.Position = .front
    private var configured = false

    @Published var faceOK = false
    @Published var hint = "Looking for your face…"
    var onCapture: ((UIImage) -> Void)?

    // MARK: Session control

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else {
                DispatchQueue.main.async { self.hint = "Camera access denied (Settings > Privacy)" }
                return
            }
            self.sessionQueue.async {
                if !self.configured { self.configure() }
                if !self.session.isRunning { self.session.startRunning() }
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        addInput(position: position)
        if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: visionQueue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        applyOrientation()
        session.commitConfiguration()
        configured = true
    }

    private func addInput(position: AVCaptureDevice.Position) {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera,
                                                   for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        currentInput = input
    }

    private func applyOrientation() {
        for output in [photoOutput as AVCaptureOutput, videoOutput as AVCaptureOutput] {
            if let c = output.connection(with: .video), c.isVideoOrientationSupported {
                c.videoOrientation = .portrait
            }
        }
    }

    func flipCamera() {
        sessionQueue.async {
            self.session.beginConfiguration()
            if let input = self.currentInput { self.session.removeInput(input) }
            self.position = (self.position == .front) ? .back : .front
            self.addInput(position: self.position)
            self.applyOrientation()
            self.session.commitConfiguration()
        }
    }

    // MARK: Capture

    func capture() {
        photoOutput.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard let data = photo.fileDataRepresentation(),
              let image = UIImage(data: data) else { return }
        DispatchQueue.main.async { self.onCapture?(image) }
    }

    // MARK: Live face validation

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
        try? handler.perform([request])
        let (ok, text) = evaluate(request.results ?? [])
        DispatchQueue.main.async {
            self.faceOK = ok
            self.hint = text
        }
    }

    /// The guide overlay is drawn so that a correctly placed face has:
    ///  - height ≈ 46 % of the preview height (valid range 40–52 %)
    ///  - centre at x = 50 %, y ≈ 54 % from the top
    /// Tweak these numbers if you want it stricter or more relaxed.
    private func evaluate(_ faces: [VNFaceObservation]) -> (Bool, String) {
        guard !faces.isEmpty else { return (false, "No face found") }
        guard faces.count == 1, let face = faces.first else {
            return (false, "Only one person in the picture, please")
        }
        if let yaw = face.yaw?.doubleValue, abs(yaw) > 0.25 {
            return (false, "Look straight at the camera")
        }
        if let roll = face.roll?.doubleValue, abs(roll) > 0.25 {
            return (false, "Keep your head level")
        }
        let box = face.boundingBox            // normalised, origin bottom-left
        if box.height < 0.40 { return (false, "Move closer") }
        if box.height > 0.52 { return (false, "Move back") }
        let centreX = box.midX
        let centreYFromTop = 1 - box.midY
        if abs(centreX - 0.5) > 0.06 || abs(centreYFromTop - 0.54) > 0.07 {
            return (false, "Centre your face in the oval")
        }
        return (true, "Perfect – hold still and tap the button")
    }
}

// MARK: - Preview layer

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            if let c = previewLayer.connection, c.isVideoOrientationSupported {
                c.videoOrientation = .portrait
            }
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

// MARK: - Guide frame (35:45 frame + head oval)

struct GuideOverlay: View {
    let ok: Bool

    var body: some View {
        GeometryReader { geo in
            let fw = geo.size.width * 0.8
            let fh = fw * 45.0 / 35.0
            let frame = CGRect(x: (geo.size.width - fw) / 2,
                               y: (geo.size.height - fh) / 2,
                               width: fw, height: fh)
            // Head = 75 % of the photo height, 10 % margin on top
            let ow = fh * 0.525
            let oh = fh * 0.75
            let oval = CGRect(x: frame.midX - ow / 2, y: frame.minY + fh * 0.10,
                              width: ow, height: oh)
            let colour: Color = ok ? .green : .white

            ZStack {
                Path(frame).stroke(colour.opacity(0.8), lineWidth: 2)
                Path(ellipseIn: oval)
                    .stroke(colour, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Full-screen camera UI

struct CameraScreen: View {
    @ObservedObject var camera: CameraModel
    let onPhoto: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                ZStack {
                    CameraPreview(session: camera.session)
                    GuideOverlay(ok: camera.faceOK)
                }
                .aspectRatio(3.0 / 4.0, contentMode: .fit)

                Text(camera.hint)
                    .font(.headline)
                    .foregroundColor(camera.faceOK ? .green : .white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                HStack(spacing: 50) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(.white)

                    Button {
                        camera.capture()
                    } label: {
                        Circle()
                            .strokeBorder(.white, lineWidth: 4)
                            .background(Circle().fill(camera.faceOK ? Color.green : Color.gray))
                            .frame(width: 74, height: 74)
                    }
                    .disabled(!camera.faceOK)

                    Button {
                        camera.flipCamera()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                            .font(.title)
                            .foregroundColor(.white)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear {
            camera.onCapture = { image in
                onPhoto(image)
                dismiss()
            }
            camera.start()
        }
        .onDisappear { camera.stop() }
    }
}
