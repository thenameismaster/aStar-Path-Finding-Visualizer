import Foundation
import Speech
import AVFoundation

/// On-device speech recognition that tracks where the speaker is in the script,
/// so the prompter scrolls to match the voice instead of a fixed speed.
/// Uses its own AVAudioEngine tap; works alongside the capture session's mic input.
final class VoiceFollower: ObservableObject {
    /// Index of the word in the script the speaker most recently said.
    @Published private(set) var currentWordIndex = 0
    @Published private(set) var isRunning = false
    @Published private(set) var unavailableReason: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var scriptWords: [String] = []
    private var anchor = 0  // words before the current recognition segment

    static func normalize(_ s: Substring) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    func prepare(script: String) {
        scriptWords = script.split { $0.isWhitespace || $0.isNewline }.map(Self.normalize)
        currentWordIndex = 0
        anchor = 0
    }

    func start() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard status == .authorized else { self?.unavailableReason = "Speech recognition not allowed"; return }
                self?.begin()
            }
        }
    }

    private func begin() {
        guard let recognizer, recognizer.isAvailable else { unavailableReason = "Speech recognizer unavailable"; return }
        stop()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.taskHint = .dictation
        request = req

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in req.append(buf) }
        engine.prepare()
        do { try engine.start() } catch { unavailableReason = error.localizedDescription; return }
        isRunning = true

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let spoken = result.bestTranscription.segments.map { Self.normalize(Substring($0.substring)) }
                DispatchQueue.main.async { self.match(spoken) }
                if result.isFinal { DispatchQueue.main.async { self.restartSegment() } }
            }
            if error != nil { DispatchQueue.main.async { self.restartSegment() } }
        }
    }

    /// Recognition tasks end after ~1 min or on silence; chain a new one keeping position.
    private func restartSegment() {
        guard isRunning else { return }
        anchor = currentWordIndex
        begin()
    }

    /// Fuzzy-align the last few spoken words to the script near the current position.
    private func match(_ spoken: [String]) {
        guard !spoken.isEmpty, !scriptWords.isEmpty else { return }
        let tail = Array(spoken.suffix(4))
        let windowStart = max(0, currentWordIndex - 5)
        let windowEnd = min(scriptWords.count, currentWordIndex + 40)
        guard windowStart < windowEnd else { return }
        var bestIdx = currentWordIndex, bestScore = 0
        for i in windowStart..<windowEnd {
            var score = 0
            for (k, w) in tail.reversed().enumerated() {
                let j = i - k
                if j >= 0, scriptWords[j] == w || (w.count > 3 && scriptWords[j].hasPrefix(w.prefix(4))) { score += 1 }
            }
            // Prefer moving forward, slightly penalize distance.
            if score > bestScore || (score == bestScore && score > 0 && abs(i - currentWordIndex) < abs(bestIdx - currentWordIndex)) {
                bestScore = score; bestIdx = i
            }
        }
        if bestScore >= min(2, tail.count) { currentWordIndex = max(currentWordIndex, bestIdx) }
    }

    func stop() {
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        isRunning = false
    }

    func reset() { currentWordIndex = 0; anchor = 0 }
}
