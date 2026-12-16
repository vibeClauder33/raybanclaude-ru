import Foundation
@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import UIKit

// MARK: - Detected QR/barcode

struct DetectedCode: Equatable {
    let type: String
    let value: String
    let timestamp: Date

    static func == (lhs: DetectedCode, rhs: DetectedCode) -> Bool {
        lhs.type == rhs.type && lhs.value == rhs.value
    }

    /// Readable name of the code type
    var typeLabel: String {
        type.replacingOccurrences(of: "org.iso.", with: "")
            .replacingOccurrences(of: "org.gs1.", with: "")
            .uppercased()
    }
}

// MARK: - iPhone camera

@MainActor
final class CameraManager: NSObject, ObservableObject, FrameSource {
    @Published private(set) var latestFrame: Data?
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var connectionStatus: FrameSourceStatus = .disconnected
    @Published private(set) var frameCount: Int = 0
    @Published var lastDetectedCode: DetectedCode?

    let sourceType: FrameSourceType = .iPhone
    nonisolated let captureSession = AVCaptureSession()

    private let videoOutput = AVCaptureVideoDataOutput()
    private let metadataOutput = AVCaptureMetadataOutput()
    /// All session changes run on this queue (Apple recommendation, does not block the UI)
    private nonisolated let sessionQueue = DispatchQueue(label: "camera.session")
    private nonisolated let processor = FrameProcessor()
    private var isConfigured = false

    /// The last few seconds – for questions about movement ("что происходит?")
    private var recentFrames: [(date: Date, jpeg: Data)] = []
    private let sheetFrameCount = 4
    private let sheetSpacing: TimeInterval = 0.9
    private let sheetMaxAge: TimeInterval = 12
    /// An older frame no longer shows what the user is seeing (e.g. iPhone was locked in the meantime)
    private let frameMaxAge: TimeInterval = 6
    private var latestFrameDate: Date = .distantPast

    private var lastCodeValue: String?
    private var lastCodeTime: Date = .distantPast
    private let codeDebounceInterval: TimeInterval = 3.0

    private let supportedCodeTypes: [AVMetadataObject.ObjectType] = [
        .qr, .ean13, .ean8, .code128, .code39, .upce, .pdf417, .aztec, .dataMatrix,
    ]

    func configure(frameInterval: TimeInterval = 1.0, jpegQuality: CGFloat = 0.85) {
        processor.update(frameInterval: frameInterval, jpegQuality: jpegQuality)
    }

    func start() throws {
        if !isConfigured {
            try configureSession()
            isConfigured = true
        }
        connectionStatus = .connecting
        sessionQueue.async { [captureSession] in
            if !captureSession.isRunning { captureSession.startRunning() }
            let running = captureSession.isRunning
            Task { @MainActor [weak self] in
                self?.isRunning = running
                self?.connectionStatus = running ? .connected : .error("Камера не запустилась")
            }
        }
    }

    /// Always stops – even if startup is still in progress (a running startup used to be missed).
    func stop() {
        sessionQueue.async { [captureSession] in
            if captureSession.isRunning { captureSession.stopRunning() }
        }
        isRunning = false
        connectionStatus = .disconnected
    }

    /// Only a current frame – a stale one used to be sent as if it were the present
    func consumeFrame() -> Data? {
        guard isRunning, Date().timeIntervalSince(latestFrameDate) < frameMaxAge else { return nil }
        return latestFrame
    }

    private func remember(_ jpeg: Data) {
        let now = Date()
        latestFrame = jpeg
        latestFrameDate = now
        frameCount += 1
        if let last = recentFrames.last, now.timeIntervalSince(last.date) < sheetSpacing { return }
        recentFrames.append((now, jpeg))
        if recentFrames.count > sheetFrameCount { recentFrames.removeFirst() }
    }

    /// The last four moments as one 2×2 image, oldest at the top left – costs no more than a single photo
    func contactSheet() -> (data: Data, frames: Int)? {
        let now = Date()
        let images = recentFrames
            .filter { now.timeIntervalSince($0.date) < sheetMaxAge }
            .compactMap { UIImage(data: $0.jpeg) }
        guard isRunning, images.count == sheetFrameCount, consumeFrame() != nil else { return nil }
        let cell = CGSize(width: 720, height: 1280)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: cell.width * 2, height: cell.height * 2), format: format)
        let data = renderer.jpegData(withCompressionQuality: 0.8) { _ in
            for (index, image) in images.enumerated() {
                let origin = CGPoint(x: CGFloat(index % 2) * cell.width, y: CGFloat(index / 2) * cell.height)
                image.draw(in: CGRect(origin: origin, size: cell))
            }
        }
        return (data, images.count)
    }

    func capturePhoto() async -> Data? {
        guard isRunning else { return nil }
        return await processor.nextFrame(quality: 0.92) ?? consumeFrame()
    }

    /// The iPhone camera runs as a viewfinder anyway while the app is open
    func prepareCapture() {}

    // MARK: - Setup

    private func configureSession() throws {
        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }
        captureSession.sessionPreset = .hd1920x1080

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              captureSession.canAddInput(input) else {
            throw CameraError.noCameraAvailable
        }
        captureSession.addInput(input)

        do {
            try camera.lockForConfiguration()
            camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
            camera.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
            if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
            if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
            camera.unlockForConfiguration()
        } catch {
            print("[Camera] Device not configurable: \(error)")
        }

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        processor.onFrame = { [weak self] jpeg in
            Task { @MainActor [weak self] in
                self?.remember(jpeg)
            }
        }
        videoOutput.setSampleBufferDelegate(processor, queue: processor.queue)
        if captureSession.canAddOutput(videoOutput) {
            captureSession.addOutput(videoOutput)
        }
        // Portrait: without this rotation, images reached Claude rotated by 90°
        if let connection = videoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }

        if captureSession.canAddOutput(metadataOutput) {
            captureSession.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
            metadataOutput.metadataObjectTypes = supportedCodeTypes.filter {
                metadataOutput.availableMetadataObjectTypes.contains($0)
            }
        }
    }

    fileprivate func handle(code value: String, type: String) {
        let now = Date()
        if value == lastCodeValue && now.timeIntervalSince(lastCodeTime) < codeDebounceInterval { return }
        lastCodeValue = value
        lastCodeTime = now
        lastDetectedCode = DetectedCode(type: type, value: value, timestamp: now)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}

// MARK: - QR/barcode detection

extension CameraManager: AVCaptureMetadataOutputObjectsDelegate {
    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = code.stringValue else { return }
        let type = code.type.rawValue
        MainActor.assumeIsolated {
            handle(code: value, type: type)
        }
    }
}

// MARK: - Image processing (runs on its own queue, not on the main thread)

/// Converts camera frames to JPEG, throttled. One CIContext is reused
/// (a new one used to be created per frame – expensive).
final class FrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "camera.frames")
    var onFrame: ((Data) -> Void)?

    private let context = CIContext()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private let lock = NSLock()
    private var frameInterval: TimeInterval = 1.0
    private var jpegQuality: CGFloat = 0.85
    private var lastCapture: Date = .distantPast
    private var waiter: (id: Int, quality: CGFloat, continuation: CheckedContinuation<Data?, Never>)?
    private var waiterId = 0

    func update(frameInterval: TimeInterval, jpegQuality: CGFloat) {
        lock.lock(); defer { lock.unlock() }
        self.frameInterval = frameInterval
        self.jpegQuality = jpegQuality
    }

    /// Returns the next camera frame in high quality (waits at most 2 s).
    func nextFrame(quality: CGFloat) async -> Data? {
        await withCheckedContinuation { continuation in
            lock.lock()
            waiter?.continuation.resume(returning: nil)
            waiterId += 1
            let id = waiterId
            waiter = (id, quality, continuation)
            lock.unlock()
            queue.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.finishWaiter(with: nil, onlyId: id) // must not cancel a later photo
            }
        }
    }

    private func finishWaiter(with data: Data?, onlyId: Int? = nil) {
        lock.lock()
        if let onlyId, waiter?.id != onlyId {
            lock.unlock()
            return
        }
        let pending = waiter
        waiter = nil
        lock.unlock()
        pending?.continuation.resume(returning: data)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        lock.lock()
        let now = Date()
        let pendingQuality = waiter?.quality
        let due = now.timeIntervalSince(lastCapture) >= frameInterval
        let quality = pendingQuality ?? jpegQuality
        if due || pendingQuality != nil { lastCapture = now }
        lock.unlock()
        guard due || pendingQuality != nil, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let image = CIImage(cvPixelBuffer: buffer)
        let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
        guard let jpeg = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: options) else { return }
        if pendingQuality != nil { finishWaiter(with: jpeg) }
        onFrame?(jpeg)
    }
}

enum CameraError: LocalizedError {
    case noCameraAvailable

    var errorDescription: String? {
        switch self {
        case .noCameraAvailable: return "Камера недоступна"
        }
    }
}
