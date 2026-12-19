import AVFoundation
import Photos
import UIKit
import Combine

/// Native AVFoundation capture pipeline: 4K up to 60 fps, HEVC / H.264 / ProRes,
/// SDR / HDR (Dolby Vision HLG) / Apple Log, cinematic stabilization, lens switching,
/// zoom, tap-to-focus/expose, external & built-in mics, and Photos export.
final class CameraEngine: NSObject, ObservableObject {
    enum State: Equatable { case idle, ready, recording, failed(String) }

    @Published private(set) var state: State = .idle
    @Published private(set) var recordingDuration: TimeInterval = 0
    @Published private(set) var zoomFactor: CGFloat = 1
    @Published private(set) var availableLenses: [AVCaptureDevice.DeviceType] = []
    @Published private(set) var currentLens: AVCaptureDevice.DeviceType = .builtInWideAngleCamera
    @Published private(set) var activeFormatDescription = ""
    @Published private(set) var audioLevel: Float = 0  // 0...1
    @Published private(set) var lastSavedURL: URL?
    @Published var torchOn = false { didSet { applyTorch() } }

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private let audioDataOutput = AVCaptureAudioDataOutput()
    private var settings = CaptureSettings.load()
    private var timer: Timer?
    private var recordStart: Date?

    // MARK: Permissions

    static func requestPermissions() async -> Bool {
        let v = await AVCaptureDevice.requestAccess(for: .video)
        let a = await AVCaptureDevice.requestAccess(for: .audio)
        return v && a
    }

    // MARK: Configuration

    func configure(with settings: CaptureSettings) {
        self.settings = settings
        sessionQueue.async { [weak self] in self?.configureSession() }
    }

    func start() { sessionQueue.async { if !self.session.isRunning { self.session.startRunning() } } }
    func stop() { sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } } }

    private func configureSession() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // Let us pick the exact format ourselves.
        session.sessionPreset = .inputPriority
        session.automaticallyConfiguresApplicationAudioSession = false
        configureAudioSession()

        // Video input
        if let old = videoInput { session.removeInput(old) }
        let position: AVCaptureDevice.Position = settings.useFrontCamera ? .front : .back
        let lenses = discoverLenses(position: position)
        let lens = lenses.contains(currentLens) ? currentLens : (lenses.first ?? .builtInWideAngleCamera)
        guard let device = AVCaptureDevice.default(lens, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            publish(.failed("Camera unavailable")); return
        }
        session.addInput(input)
        videoInput = input

        // Audio input (uses the preferred route: built-in, USB-C, Bluetooth or Lightning mics)
        if audioInput == nil, let mic = AVCaptureDevice.default(for: .audio),
           let aIn = try? AVCaptureDeviceInput(device: mic), session.canAddInput(aIn) {
            session.addInput(aIn)
            audioInput = aIn
        }

        if !session.outputs.contains(movieOutput), session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }
        if !session.outputs.contains(audioDataOutput), session.canAddOutput(audioDataOutput) {
            audioDataOutput.setSampleBufferDelegate(self, queue: DispatchQueue(label: "camera.audiometer"))
            session.addOutput(audioDataOutput)
        }

        applyFormat(to: device)
        applyConnectionSettings()

        DispatchQueue.main.async {
            self.availableLenses = lenses
            self.currentLens = lens
            self.zoomFactor = device.videoZoomFactor
            if self.state != .recording { self.state = .ready }
        }
    }

    private func configureAudioSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .videoRecording,
                           options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers])
        try? s.setPreferredSampleRate(48_000)
        try? s.setActive(true)
    }

    private func discoverLenses(position: AVCaptureDevice.Position) -> [AVCaptureDevice.DeviceType] {
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera]
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: position).devices
        return types.filter { t in found.contains { $0.deviceType == t } }
    }

    /// Choose the best format matching resolution + fps + color mode.
    private func applyFormat(to device: AVCaptureDevice) {
        let targetWidth: Int32 = settings.resolution == .uhd4K ? 3840 : 1920
        let wantedSpace: AVCaptureColorSpace = {
            switch settings.colorMode {
            case .sdr: return .sRGB
            case .hdr: return .HLG_BT2020
            case .appleLog: return .appleLog
            }
        }()

        func supportsFPS(_ f: AVCaptureDevice.Format) -> Bool {
            f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= settings.fps - 0.01 }
        }
        let candidates = device.formats.filter {
            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return d.width == targetWidth && supportsFPS($0)
        }
        // Prefer the requested color space, then 10-bit, then highest fps headroom.
        let best = candidates
            .filter { $0.supportedColorSpaces.contains(wantedSpace) }
            .max { a, b in score(a) < score(b) }
            ?? candidates.max { a, b in score(a) < score(b) }

        guard let format = best else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            if format.supportedColorSpaces.contains(wantedSpace) {
                device.activeColorSpace = wantedSpace
            }
            let duration = CMTime(value: 1, timescale: CMTimeScale(settings.fps))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = true }
            if format.isVideoHDRSupported, settings.colorMode == .hdr {
                device.automaticallyAdjustsVideoHDREnabled = true
            }
            device.unlockForConfiguration()
        } catch {
            publish(.failed("Could not configure format: \(error.localizedDescription)"))
        }

        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let space = device.activeColorSpace == .appleLog ? "Log" : (device.activeColorSpace == .HLG_BT2020 ? "HDR" : "SDR")
        DispatchQueue.main.async {
            self.activeFormatDescription = "\(dims.width)×\(dims.height) · \(Int(self.settings.fps)) fps · \(space) · \(self.settings.codec.rawValue)"
        }
    }

    private func score(_ f: AVCaptureDevice.Format) -> Double {
        let subtype = CMFormatDescriptionGetMediaSubType(f.formatDescription)
        let tenBit = subtype == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || subtype == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        let maxFPS = f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        return (tenBit ? 1000 : 0) + (f.isVideoStabilizationModeSupported(.cinematicExtended) ? 100 : 0) - maxFPS * 0.01
    }

    private func applyConnectionSettings() {
        guard let conn = movieOutput.connection(with: .video) else { return }

        if conn.isVideoStabilizationSupported {
            let mode: AVCaptureVideoStabilizationMode = {
                switch settings.stabilization {
                case .off: return .off
                case .standard: return .standard
                case .cinematic: return .cinematic
                case .cinematicExtended: return .cinematicExtended
                case .action:
                    if #available(iOS 18.0, *) { return .cinematicExtendedEnhanced }
                    return .cinematicExtended
                }
            }()
            conn.preferredVideoStabilizationMode = mode
        }
        if conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = settings.useFrontCamera
        }

        // Codec
        let available = movieOutput.availableVideoCodecTypes
        let codec: AVVideoCodecType = {
            switch settings.codec {
            case .proRes422HQ where available.contains(.proRes422HQ): return .proRes422HQ
            case .hevc where available.contains(.hevc): return .hevc
            default: return .h264
            }
        }()
        var out: [String: Any] = [AVVideoCodecKey: codec]
        // Apple Log and ProRes are best kept untouched; otherwise allow high bitrate for HEVC.
        if codec == .hevc || codec == .h264 {
            let px = settings.resolution == .uhd4K ? 3840 * 2160 : 1920 * 1080
            let bitrate = Double(px) * settings.fps * 0.25 // generous bits-per-pixel
            out[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: Int(bitrate)]
        }
        movieOutput.setOutputSettings(out, for: conn)
    }

    // MARK: Orientation

    func updateRotation(for orientation: UIDeviceOrientation) {
        sessionQueue.async {
            guard let conn = self.movieOutput.connection(with: .video), self.state != .recording else { return }
            let angle: CGFloat
            switch orientation {
            case .landscapeLeft: angle = self.settings.useFrontCamera ? 180 : 0
            case .landscapeRight: angle = self.settings.useFrontCamera ? 0 : 180
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if conn.isVideoRotationAngleSupported(angle) { conn.videoRotationAngle = angle }
        }
    }

    // MARK: Controls

    func switchCamera() {
        guard state != .recording else { return }
        settings.useFrontCamera.toggle()
        settings.save()
        currentLens = .builtInWideAngleCamera
        sessionQueue.async { self.configureSession() }
    }

    func selectLens(_ lens: AVCaptureDevice.DeviceType) {
        guard state != .recording else { return }
        currentLens = lens
        sessionQueue.async { self.configureSession() }
    }

    func setZoom(_ factor: CGFloat, ramp: Bool = false) {
        sessionQueue.async {
            guard let d = self.videoInput?.device else { return }
            let clamped = max(d.minAvailableVideoZoomFactor, min(factor, min(d.maxAvailableVideoZoomFactor, 15)))
            do {
                try d.lockForConfiguration()
                if ramp { d.ramp(toVideoZoomFactor: clamped, withRate: 4) } else { d.videoZoomFactor = clamped }
                d.unlockForConfiguration()
                DispatchQueue.main.async { self.zoomFactor = clamped }
            } catch {}
        }
    }

    /// Point in device coordinates (0...1), from AVCaptureVideoPreviewLayer.captureDevicePointConverted.
    func focus(at point: CGPoint, lock: Bool = false) {
        sessionQueue.async {
            guard let d = self.videoInput?.device else { return }
            do {
                try d.lockForConfiguration()
                if d.isFocusPointOfInterestSupported {
                    d.focusPointOfInterest = point
                    d.focusMode = lock ? .autoFocus : .continuousAutoFocus
                }
                if d.isExposurePointOfInterestSupported {
                    d.exposurePointOfInterest = point
                    d.exposureMode = lock ? .autoExpose : .continuousAutoExposure
                }
                d.isSubjectAreaChangeMonitoringEnabled = !lock
                d.unlockForConfiguration()
            } catch {}
        }
    }

    func setExposureBias(_ bias: Float) {
        sessionQueue.async {
            guard let d = self.videoInput?.device else { return }
            try? d.lockForConfiguration()
            d.setExposureTargetBias(max(d.minExposureTargetBias, min(bias, d.maxExposureTargetBias)))
            d.unlockForConfiguration()
        }
    }

    private func applyTorch() {
        sessionQueue.async {
            guard let d = self.videoInput?.device, d.hasTorch else { return }
            try? d.lockForConfiguration()
            d.torchMode = self.torchOn ? .on : .off
            d.unlockForConfiguration()
        }
    }

    // MARK: Recording

    func startRecording() {
        sessionQueue.async {
            guard !self.movieOutput.isRecording else { return }
            if self.settings.lockExposureDuringRecording, let d = self.videoInput?.device {
                try? d.lockForConfiguration()
                if d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
                if d.isWhiteBalanceModeSupported(.locked) { d.whiteBalanceMode = .locked }
                d.unlockForConfiguration()
            }
            let ext = "mov"
            let url = Self.recordingsDirectory
                .appendingPathComponent("ProPrompter_\(Self.stamp()).\(ext)")
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async {
                self.state = .recording
                self.recordStart = .now
                self.recordingDuration = 0
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    guard let self, let s = self.recordStart else { return }
                    self.recordingDuration = Date.now.timeIntervalSince(s)
                }
                UIApplication.shared.isIdleTimerDisabled = true
            }
        }
    }

    func stopRecording() {
        sessionQueue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
        }
    }

    static var recordingsDirectory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func stamp() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd_HHmmss"; return f.string(from: .now)
    }

    private func publish(_ s: State) { DispatchQueue.main.async { self.state = s } }
}

extension CameraEngine: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        // Restore auto exposure/WB
        if let d = videoInput?.device {
            try? d.lockForConfiguration()
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
            d.unlockForConfiguration()
        }
        DispatchQueue.main.async {
            self.timer?.invalidate()
            self.state = .ready
            self.lastSavedURL = url
            UIApplication.shared.isIdleTimerDisabled = false
        }
        let success = error == nil || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false)
        guard success, settings.saveToPhotos else { return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                let opts = PHAssetResourceCreationOptions()
                opts.shouldMoveFile = false // keep a copy in the app's Recordings folder (Files app)
                req.addResource(with: .video, fileURL: url, options: opts)
            }
        }
    }
}

extension CameraEngine: AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let ch = connection.audioChannels.first else { return }
        // averagePowerLevel is dBFS (-160...0); map -50...0 to 0...1
        let level = max(0, min(1, (ch.averagePowerLevel + 50) / 50))
        DispatchQueue.main.async { self.audioLevel = level }
    }
}
