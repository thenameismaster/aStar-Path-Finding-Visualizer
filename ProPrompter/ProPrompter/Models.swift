import Foundation
import SwiftData
import SwiftUI

@Model
final class Script {
    var title: String
    var body: String
    var createdAt: Date
    var updatedAt: Date

    init(title: String = "Untitled", body: String = "") {
        self.title = title
        self.body = body
        self.createdAt = .now
        self.updatedAt = .now
    }

    var wordCount: Int { body.split { $0.isWhitespace || $0.isNewline }.count }
    /// Estimated read time at a given words-per-minute.
    func readTime(wpm: Double) -> TimeInterval { Double(wordCount) / max(wpm, 1) * 60 }
}

/// All teleprompter settings, persisted with @AppStorage-compatible keys.
struct PrompterSettings: Codable, Equatable {
    var fontSize: Double = 38
    var lineSpacing: Double = 10
    var horizontalMargin: Double = 24
    var speed: Double = 60            // points per second
    var mirrorHorizontal = false      // for beam-splitter rigs
    var mirrorVertical = false
    var textColor: ColorChoice = .white
    var backgroundOpacity: Double = 0.55
    var prompterHeightFraction: Double = 0.42 // portion of screen covered (top, near lens)
    var countdownSeconds: Int = 3
    var showReadingGuide = true
    var guidePosition: Double = 0.25  // 0 = top, 1 = bottom of prompter area
    var voiceFollow = false
    var autoStartScrollWithRecording = true
    var fontWeightBold = true
    var alignment: AlignmentChoice = .center

    enum ColorChoice: String, Codable, CaseIterable, Identifiable {
        case white, yellow, green, cyan
        var id: String { rawValue }
        var color: Color {
            switch self {
            case .white: .white
            case .yellow: .yellow
            case .green: .green
            case .cyan: .cyan
            }
        }
    }

    enum AlignmentChoice: String, Codable, CaseIterable, Identifiable {
        case leading, center
        var id: String { rawValue }
        var text: TextAlignment { self == .center ? .center : .leading }
    }

    static func load() -> PrompterSettings {
        guard let d = UserDefaults.standard.data(forKey: "prompterSettings"),
              let s = try? JSONDecoder().decode(PrompterSettings.self, from: d) else { return .init() }
        return s
    }
    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "prompterSettings") }
    }
}

/// Camera recording options.
struct CaptureSettings: Codable, Equatable {
    enum Resolution: String, Codable, CaseIterable, Identifiable {
        case hd1080 = "1080p", uhd4K = "4K"
        var id: String { rawValue }
    }
    enum Codec: String, Codable, CaseIterable, Identifiable {
        case hevc = "HEVC", h264 = "H.264", proRes422HQ = "ProRes 422 HQ"
        var id: String { rawValue }
    }
    enum ColorMode: String, Codable, CaseIterable, Identifiable {
        case sdr = "SDR", hdr = "HDR (Dolby Vision)", appleLog = "Apple Log"
        var id: String { rawValue }
    }
    enum Stabilization: String, Codable, CaseIterable, Identifiable {
        case off = "Off", standard = "Standard", cinematic = "Cinematic", cinematicExtended = "Cinematic Extended", action = "Action"
        var id: String { rawValue }
    }

    var resolution: Resolution = .uhd4K
    var fps: Double = 30
    var codec: Codec = .hevc
    var colorMode: ColorMode = .hdr
    var stabilization: Stabilization = .cinematicExtended
    var useFrontCamera = true
    var saveToPhotos = true
    var showGrid = false
    var lockExposureDuringRecording = false

    static func load() -> CaptureSettings {
        guard let d = UserDefaults.standard.data(forKey: "captureSettings"),
              let s = try? JSONDecoder().decode(CaptureSettings.self, from: d) else { return .init() }
        return s
    }
    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "captureSettings") }
    }
}
