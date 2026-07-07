import AVFoundation
import CoreImage
import ImageIO
import UIKit

/// Capture engine for the shoot screen. Owns an AVCaptureSession on a private
/// queue, publishes portrait-upright preview frames as CIImages, and falls
/// back to a procedurally generated animated scene when no camera hardware
/// exists (iOS Simulator) so the whole shoot pipeline stays exercisable.
final class CameraService: NSObject, ObservableObject {

    // MARK: - Published state (main thread)

    @Published private(set) var authorizationDenied = false
    @Published private(set) var isCameraAvailable = true
    @Published private(set) var isFlashAvailable = false
    @Published private(set) var position: AVCaptureDevice.Position = .back
    @Published private(set) var zoomFactor: CGFloat = 1

    /// Latest preview frame, already portrait-upright (and mirrored for the
    /// front camera). Invoked on the private session queue.
    var onPreviewFrame: ((CIImage) -> Void)? {
        get { frameLock.lock(); defer { frameLock.unlock() }; return frameHandler }
        set { frameLock.lock(); frameHandler = newValue; frameLock.unlock() }
    }

    // MARK: - Private state (session-queue confined unless noted)

    private let sessionQueue = DispatchQueue(label: "com.nicksepka.sedatedlens.camera.session")
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var videoDevice: AVCaptureDevice?
    private var videoInput: AVCaptureDeviceInput?
    private var desiredPosition: AVCaptureDevice.Position = .back
    private var configured = false
    private var hardwareAvailable = true
    private var started = false

    private let frameLock = NSLock()
    private var frameHandler: ((CIImage) -> Void)?   // guarded by frameLock

    // AVCapturePhotoOutput does not retain its delegates; keep them alive
    // until their capture finishes.
    private var photoDelegates: [Int64: PhotoDelegate] = [:]

    private var fallbackTimer: DispatchSourceTimer?
    private var fallbackEpoch = Date()
    private lazy var fallbackContext = CIContext()

    // MARK: - Lifecycle (safe to call repeatedly)

    func start() {
        sessionQueue.async { self.startOnQueue() }
    }

    func stop() {
        sessionQueue.async {
            self.started = false
            self.stopFallbackOnQueue()
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func startOnQueue() {
        guard !started else { return }
        started = true

        guard Self.discoverCamera(position: .unspecified) != nil else {
            enterFallbackModeOnQueue()
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRunOnQueue()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                self.sessionQueue.async {
                    guard self.started else { return }
                    if granted {
                        self.configureAndRunOnQueue()
                    } else {
                        self.publish { $0.authorizationDenied = true }
                    }
                }
            }
        default:
            publish { $0.authorizationDenied = true }
        }
    }

    private func configureAndRunOnQueue() {
        if !configured { configureSessionOnQueue() }
        guard configured else {
            // Hardware exists but the session could not be built; degrade to
            // the synthetic scene rather than a dead screen.
            enterFallbackModeOnQueue()
            return
        }
        publish { $0.authorizationDenied = false }
        if !session.isRunning { session.startRunning() }
    }

    private func enterFallbackModeOnQueue() {
        hardwareAvailable = false
        publish {
            $0.isCameraAvailable = false
            $0.isFlashAvailable = false
        }
        startFallbackOnQueue()
    }

    // MARK: - Session configuration

    private func configureSessionOnQueue() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.sessionPreset = .photo

        guard let device = Self.discoverCamera(position: desiredPosition)
                ?? Self.discoverCamera(position: .unspecified),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else { return }
        session.addInput(input)
        videoInput = input
        videoDevice = device
        desiredPosition = device.position == .front ? .front : .back

        guard session.canAddOutput(photoOutput) else { return }
        session.addOutput(photoOutput)

        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: sessionQueue)
        guard session.canAddOutput(videoOutput) else { return }
        session.addOutput(videoOutput)

        configured = true
        normalizeVideoConnectionOnQueue()
        publishDeviceStateOnQueue()
    }

    // Keep the video connection sensor-native and unmirrored so the CIImage
    // orientation applied in the sample-buffer delegate is the single source
    // of truth for rotation/mirroring.
    private func normalizeVideoConnectionOnQueue() {
        guard let connection = videoOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(0) {
            connection.videoRotationAngle = 0
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func publishDeviceStateOnQueue() {
        let pos = desiredPosition
        let flash = (videoDevice?.hasFlash ?? false) && photoOutput.supportedFlashModes.contains(.on)
        let zoom = videoDevice?.videoZoomFactor ?? 1
        publish {
            $0.position = pos
            $0.isFlashAvailable = flash
            $0.zoomFactor = zoom
        }
    }

    private static func discoverCamera(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video,
            position: position
        ).devices.first
    }

    // MARK: - Controls

    func switchCamera() {
        sessionQueue.async {
            guard self.hardwareAvailable else {
                // The synthetic scene has no second camera; still flip the badge.
                let flipped: AVCaptureDevice.Position = self.desiredPosition == .back ? .front : .back
                self.desiredPosition = flipped
                self.publish { $0.position = flipped }
                return
            }
            guard self.configured else { return }
            let target: AVCaptureDevice.Position = self.desiredPosition == .back ? .front : .back
            guard let device = Self.discoverCamera(position: target),
                  let input = try? AVCaptureDeviceInput(device: device) else { return }

            self.session.beginConfiguration()
            if let old = self.videoInput { self.session.removeInput(old) }
            if self.session.canAddInput(input) {
                self.session.addInput(input)
                self.videoInput = input
                self.videoDevice = device
                self.desiredPosition = target
            } else if let old = self.videoInput, self.session.canAddInput(old) {
                self.session.addInput(old)   // restore the previous input on failure
            }
            self.session.commitConfiguration()
            self.normalizeVideoConnectionOnQueue()
            self.publishDeviceStateOnQueue()
        }
    }

    /// Clamped to the device's available zoom range (capped at 10x).
    func setZoom(_ factor: CGFloat) {
        sessionQueue.async {
            guard let device = self.videoDevice else {
                // Fallback mode: track the value for the UI badge only.
                let clamped = min(max(factor, 1), 5)
                self.publish { $0.zoomFactor = clamped }
                return
            }
            let upper = min(device.maxAvailableVideoZoomFactor, 10)
            let clamped = min(max(factor, device.minAvailableVideoZoomFactor), upper)
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = clamped
                device.unlockForConfiguration()
                self.publish { $0.zoomFactor = clamped }
            } catch {
                // Leave zoom untouched if the device refuses configuration.
            }
        }
    }

    /// `devicePoint` is in AVFoundation's sensor point-of-interest space (0-1).
    func focus(at devicePoint: CGPoint) {
        sessionQueue.async {
            guard let device = self.videoDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                }
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                }
                if device.isExposureModeSupported(.autoExpose) {
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {
                // Focus is best-effort; ignore configuration failures.
            }
        }
    }

    /// Converts a normalized (0-1, top-left origin) point in the upright
    /// preview into the sensor-space point `focus(at:)` expects. Accounts for
    /// the 90-degree buffer rotation and the front camera mirror.
    func focusDevicePoint(fromNormalized p: CGPoint) -> CGPoint {
        position == .front
            ? CGPoint(x: p.y, y: p.x)
            : CGPoint(x: p.y, y: 1 - p.x)
    }

    // MARK: - Still capture

    /// Delivers a full-resolution, portrait-upright (orientation .up) UIImage
    /// on the main thread, or nil on failure.
    func capturePhoto(flash: AVCaptureDevice.FlashMode, completion: @escaping (UIImage?) -> Void) {
        sessionQueue.async {
            guard self.hardwareAvailable else {
                let image = self.fallbackStillOnQueue()
                DispatchQueue.main.async { completion(image) }
                return
            }
            guard self.configured, self.session.isRunning else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let settings = AVCapturePhotoSettings()
            if self.photoOutput.supportedFlashModes.contains(flash) {
                settings.flashMode = flash
            }
            if let connection = self.photoOutput.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
                // Mirror the front still so it matches the mirrored preview.
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = self.desiredPosition == .front
                }
            }

            let id = settings.uniqueID
            let delegate = PhotoDelegate { [weak self] image in
                self?.sessionQueue.async { self?.photoDelegates[id] = nil }
                DispatchQueue.main.async { completion(image) }
            }
            self.photoDelegates[id] = delegate
            self.photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
        private let handler: (UIImage?) -> Void
        init(handler: @escaping (UIImage?) -> Void) { self.handler = handler }

        func photoOutput(_ output: AVCapturePhotoOutput,
                         didFinishProcessingPhoto photo: AVCapturePhoto,
                         error: Error?) {
            guard error == nil,
                  let data = photo.fileDataRepresentation(),
                  let image = UIImage(data: data) else {
                handler(nil)
                return
            }
            handler(CameraService.normalizedUpright(image))
        }
    }

    // Downstream CIImage conversion drops UIImage orientation metadata, so
    // bake the EXIF rotation into the pixels once, here.
    private static func normalizedUpright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    // MARK: - Simulator / no-camera fallback

    private func startFallbackOnQueue() {
        guard fallbackTimer == nil else { return }
        fallbackEpoch = Date()
        let timer = DispatchSource.makeTimerSource(queue: sessionQueue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 24.0)
        timer.setEventHandler { [weak self] in
            guard let self, let handler = self.onPreviewFrame else { return }
            let t = Date().timeIntervalSince(self.fallbackEpoch)
            handler(SLTestScene.frame(at: t, size: CGSize(width: 1080, height: 1440)))
        }
        fallbackTimer = timer
        timer.resume()
    }

    private func stopFallbackOnQueue() {
        fallbackTimer?.cancel()
        fallbackTimer = nil
    }

    private func fallbackStillOnQueue() -> UIImage? {
        let t = Date().timeIntervalSince(fallbackEpoch)
        let scene = SLTestScene.frame(at: t, size: CGSize(width: 1536, height: 2048))
        guard let cg = fallbackContext.createCGImage(scene, from: scene.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: - Helpers

    private func publish(_ update: @escaping (CameraService) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            update(self)
        }
    }
}

// MARK: - Preview frames

extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let handler = onPreviewFrame,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // Buffers arrive sensor-native landscape. .right stands the back
        // camera portrait-upright; .leftMirrored does the same for the front
        // camera while keeping the selfie mirror.
        let orientation: CGImagePropertyOrientation =
            desiredPosition == .front ? .leftMirrored : .right
        handler(CIImage(cvPixelBuffer: buffer).oriented(orientation))
    }
}

// MARK: - Procedural test scene (simulator)

/// An animated stand-in scene: cool sky over a warm horizon glow, a drifting
/// low sun, two soft cool orbs, and a horizon line. Everything is built from
/// Core Image generators, so no bundled assets are needed.
private enum SLTestScene {

    static func frame(at t: TimeInterval, size: CGSize) -> CIImage {
        let w = size.width
        let h = size.height
        let extent = CGRect(origin: .zero, size: size)

        let drift = sin(t * 0.11)   // slow -1...1 oscillation
        let horizonY = h * (0.40 + 0.015 * sin(t * 0.07))

        let zenith = CIColor(red: 0.13 + 0.05 * max(0, -drift), green: 0.19, blue: 0.33, alpha: 1)
        let glowBand = CIColor(red: 0.83, green: 0.52 + 0.08 * max(0, drift), blue: 0.34, alpha: 1)
        let sky = linearGradient(
            from: CGPoint(x: w * 0.5, y: horizonY), color0: glowBand,
            to: CGPoint(x: w * 0.5, y: h), color1: zenith,
            extent: extent)

        let ground = linearGradient(
            from: CGPoint(x: w * 0.5, y: 0),
            color0: CIColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1),
            to: CGPoint(x: w * 0.5, y: horizonY),
            color1: CIColor(red: 0.22, green: 0.19, blue: 0.20, alpha: 1),
            extent: CGRect(x: 0, y: 0, width: w, height: max(horizonY, 1)))

        let sun = radialGlow(
            center: CGPoint(x: w * (0.5 + 0.28 * sin(t * 0.05)),
                            y: horizonY + h * 0.16 + h * 0.02 * sin(t * 0.09)),
            inner: w * 0.06, outer: w * 0.30,
            color: CIColor(red: 1.0, green: 0.72, blue: 0.42, alpha: 0.9))

        let orbA = radialGlow(
            center: CGPoint(x: w * (0.24 + 0.05 * sin(t * 0.13 + 1.2)),
                            y: h * (0.74 + 0.03 * cos(t * 0.10))),
            inner: w * 0.025, outer: w * 0.13,
            color: CIColor(red: 0.55, green: 0.70, blue: 0.95, alpha: 0.35))

        let orbB = radialGlow(
            center: CGPoint(x: w * (0.80 + 0.04 * cos(t * 0.09 + 0.5)),
                            y: h * (0.62 + 0.025 * sin(t * 0.12 + 2.0))),
            inner: w * 0.02, outer: w * 0.10,
            color: CIColor(red: 0.65, green: 0.60, blue: 0.90, alpha: 0.30))

        let line = CIImage(color: CIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 0.8))
            .cropped(to: CGRect(x: 0, y: horizonY - 2, width: w, height: 4))

        var image = sky
        image = ground.composited(over: image)
        image = sun.composited(over: image)
        image = orbA.composited(over: image)
        image = orbB.composited(over: image)
        image = line.composited(over: image)
        return image.cropped(to: extent)
    }

    private static func linearGradient(from p0: CGPoint, color0: CIColor,
                                       to p1: CGPoint, color1: CIColor,
                                       extent: CGRect) -> CIImage {
        let filter = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: p0.x, y: p0.y),
            "inputColor0": color0,
            "inputPoint1": CIVector(x: p1.x, y: p1.y),
            "inputColor1": color1
        ])
        return (filter?.outputImage ?? CIImage(color: color0)).cropped(to: extent)
    }

    private static func radialGlow(center: CGPoint, inner: CGFloat, outer: CGFloat,
                                   color: CIColor) -> CIImage {
        let clear = CIColor(red: color.red, green: color.green, blue: color.blue, alpha: 0)
        let filter = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: center.x, y: center.y),
            "inputRadius0": inner,
            "inputRadius1": outer,
            "inputColor0": color,
            "inputColor1": clear
        ])
        guard let output = filter?.outputImage else { return .empty() }
        return output.cropped(to: CGRect(x: center.x - outer, y: center.y - outer,
                                         width: outer * 2, height: outer * 2))
    }
}
