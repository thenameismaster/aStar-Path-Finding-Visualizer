import SwiftUI
import AVFoundation
import AVKit

/// Full-screen recording screen: camera preview + teleprompter overlay positioned
/// right under the lens so your eyes stay near the camera.
struct RecordView: View {
    let script: Script
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraEngine()
    @StateObject private var driver = ScrollDriver()
    @StateObject private var voice = VoiceFollower()
    @State private var prompter = PrompterSettings.load()
    @State private var capture = CaptureSettings.load()
    @State private var countdown: Int?
    @State private var showSettings = false
    @State private var showPlayback = false
    @State private var permissionDenied = false
    @State private var exposureBias: Float = 0
    @State private var focusPoint: CGPoint?
    @State private var focusLocked = false
    @State private var pinchBase: CGFloat = 1
    @FocusState private var keyFocus: Bool

    private var isRecording: Bool { camera.state == .recording }
    private var totalWords: Int { max(1, script.wordCount) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                CameraPreview(session: camera.session) { point, lock in
                    camera.focus(at: point, lock: lock)
                    focusLocked = lock
                    withAnimation { focusPoint = point }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation { focusPoint = nil } }
                }
                .ignoresSafeArea()
                .gesture(MagnificationGesture()
                    .onChanged { s in camera.setZoom(pinchBase * s) }
                    .onEnded { _ in pinchBase = camera.zoomFactor })

                if capture.showGrid { GridOverlay().ignoresSafeArea().allowsHitTesting(false) }

                VStack(spacing: 0) {
                    topBar
                    TeleprompterView(
                        text: script.body,
                        settings: $prompter,
                        driver: driver,
                        voiceProgress: prompter.voiceFollow ? Double(voice.currentWordIndex) / Double(totalWords) : nil
                    )
                    .frame(height: geo.size.height * prompter.prompterHeightFraction)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 8)

                    prompterControls
                    Spacer()
                    if focusLocked { Text("AE/AF LOCK").font(.caption.bold()).padding(6).background(.yellow).foregroundStyle(.black).clipShape(Capsule()) }
                    bottomBar
                }

                if let c = countdown {
                    Text("\(c)")
                        .font(.system(size: 160, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(radius: 20)
                        .transition(.scale.combined(with: .opacity))
                        .id(c)
                }
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .focusable()
        .focused($keyFocus)
        .onKeyPress(handleKey)
        .task {
            keyFocus = true
            guard await CameraEngine.requestPermissions() else { permissionDenied = true; return }
            camera.configure(with: capture)
            camera.start()
            voice.prepare(script: script.body)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            camera.updateRotation(for: UIDevice.current.orientation)
        }
        .onDisappear { camera.stop(); voice.stop(); driver.pause() }
        .onChange(of: prompter) { _, p in p.save() }
        .sheet(isPresented: $showSettings) {
            SettingsView(prompter: $prompter, capture: $capture) {
                capture.save()
                camera.configure(with: capture)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showPlayback) {
            if let url = camera.lastSavedURL { VideoPlayer(player: AVPlayer(url: url)).ignoresSafeArea() }
        }
        .alert("Camera & microphone access needed", isPresented: $permissionDenied) {
            Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Close", role: .cancel) { dismiss() }
        }
    }

    // MARK: Bars

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .disabled(isRecording)
            Spacer()
            if isRecording {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 10, height: 10)
                    Text(timeString(camera.recordingDuration)).monospacedDigit()
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.red.opacity(0.25)).clipShape(Capsule())
            } else {
                Text(camera.activeFormatDescription).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            AudioMeter(level: camera.audioLevel).frame(width: 40, height: 14)
            Button { camera.torchOn.toggle() } label: { Image(systemName: camera.torchOn ? "bolt.fill" : "bolt.slash") }
            Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                .disabled(isRecording)
        }
        .font(.title3)
        .foregroundStyle(.white)
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private var prompterControls: some View {
        HStack(spacing: 18) {
            Button { driver.reset(); voice.reset() } label: { Image(systemName: "backward.end.fill") }
            Button { prompter.speed = max(5, prompter.speed - 10) } label: { Image(systemName: "tortoise.fill") }
            Button { driver.toggle() } label: {
                Image(systemName: driver.isPlaying ? "pause.fill" : "play.fill").frame(width: 28)
            }
            Button { prompter.speed = min(400, prompter.speed + 10) } label: { Image(systemName: "hare.fill") }
            Text("\(Int(prompter.speed))").font(.caption.monospacedDigit()).frame(width: 30)
            Button { prompter.fontSize = max(16, prompter.fontSize - 2) } label: { Image(systemName: "textformat.size.smaller") }
            Button { prompter.fontSize = min(96, prompter.fontSize + 2) } label: { Image(systemName: "textformat.size.larger") }
            Button { prompter.voiceFollow.toggle() } label: {
                Image(systemName: prompter.voiceFollow ? "waveform.circle.fill" : "waveform.circle")
            }
        }
        .font(.body)
        .foregroundStyle(.white)
        .padding(.vertical, 8)
        .padding(.horizontal, 14)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                ForEach(camera.availableLenses, id: \.self) { lens in
                    Button(lensLabel(lens)) { camera.selectLens(lens); pinchBase = 1 }
                        .font(.caption.bold())
                        .frame(width: 38, height: 38)
                        .background(camera.currentLens == lens ? .yellow : .black.opacity(0.5), in: Circle())
                        .foregroundStyle(camera.currentLens == lens ? .black : .white)
                        .disabled(isRecording)
                }
                Text(String(format: "%.1f×", camera.zoomFactor)).font(.caption.monospacedDigit()).foregroundStyle(.white)
            }
            HStack {
                Image(systemName: "sun.min").foregroundStyle(.white)
                Slider(value: $exposureBias, in: -2...2, step: 0.1).tint(.yellow)
                    .onChange(of: exposureBias) { _, b in camera.setExposureBias(b) }
                Image(systemName: "sun.max").foregroundStyle(.white)
            }
            .frame(maxWidth: 280)

            HStack {
                Button { showPlayback = true } label: {
                    Image(systemName: "play.rectangle.fill").font(.title)
                }
                .disabled(camera.lastSavedURL == nil || isRecording)
                .frame(width: 60)

                Spacer()
                Button(action: recordTapped) {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 78, height: 78)
                        RoundedRectangle(cornerRadius: isRecording ? 8 : 34)
                            .fill(.red)
                            .frame(width: isRecording ? 34 : 66, height: isRecording ? 34 : 66)
                            .animation(.spring(duration: 0.3), value: isRecording)
                    }
                }
                .sensoryFeedback(.impact, trigger: isRecording)
                Spacer()

                Button { camera.switchCamera(); pinchBase = 1 } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera.fill").font(.title)
                }
                .disabled(isRecording)
                .frame(width: 60)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 30)
        }
        .padding(.bottom, 20)
    }

    // MARK: Actions

    private func recordTapped() {
        if isRecording {
            camera.stopRecording()
            driver.pause()
            voice.stop()
            return
        }
        guard countdown == nil else { countdown = nil; return }
        runCountdown(prompter.countdownSeconds)
    }

    private func runCountdown(_ n: Int) {
        guard n > 0 else {
            countdown = nil
            camera.startRecording()
            if prompter.voiceFollow { voice.start() }
            else if prompter.autoStartScrollWithRecording { driver.play() }
            return
        }
        withAnimation { countdown = n }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard countdown == n else { return } // cancelled
            runCountdown(n - 1)
        }
    }

    /// Bluetooth page-turners / keyboards / foot pedals.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .space: driver.toggle()
        case .return: recordTapped()
        case .upArrow, .pageUp: driver.nudge(-prompter.fontSize * 3)
        case .downArrow, .pageDown: driver.nudge(prompter.fontSize * 3)
        case .leftArrow: prompter.speed = max(5, prompter.speed - 10)
        case .rightArrow: prompter.speed = min(400, prompter.speed + 10)
        default: return .ignored
        }
        return .handled
    }

    private func lensLabel(_ t: AVCaptureDevice.DeviceType) -> String {
        switch t {
        case .builtInUltraWideCamera: ".5"
        case .builtInTelephotoCamera: "Tele"
        default: "1×"
        }
    }

    private func timeString(_ t: TimeInterval) -> String {
        let s = Int(t); return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

struct AudioMeter: View {
    let level: Float
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(level > 0.9 ? .red : (level > 0.7 ? .yellow : .green))
                    .frame(width: g.size.width * CGFloat(level))
            }
        }
        .animation(.linear(duration: 0.08), value: level)
    }
}

struct GridOverlay: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                for i in 1...2 {
                    let x = g.size.width * CGFloat(i) / 3, y = g.size.height * CGFloat(i) / 3
                    p.move(to: .init(x: x, y: 0)); p.addLine(to: .init(x: x, y: g.size.height))
                    p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: g.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.3), lineWidth: 0.5)
        }
    }
}
