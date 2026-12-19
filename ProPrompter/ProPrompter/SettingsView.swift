import SwiftUI

struct SettingsView: View {
    @Binding var prompter: PrompterSettings
    @Binding var capture: CaptureSettings
    var onApplyCapture: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Video") {
                    Picker("Resolution", selection: $capture.resolution) {
                        ForEach(CaptureSettings.Resolution.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Frame rate", selection: $capture.fps) {
                        ForEach([24.0, 25, 30, 60], id: \.self) { Text("\(Int($0)) fps").tag($0) }
                    }
                    Picker("Codec", selection: $capture.codec) {
                        ForEach(CaptureSettings.Codec.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Color", selection: $capture.colorMode) {
                        ForEach(CaptureSettings.ColorMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Stabilization", selection: $capture.stabilization) {
                        ForEach(CaptureSettings.Stabilization.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Front camera", isOn: $capture.useFrontCamera)
                    Toggle("Lock exposure & WB while recording", isOn: $capture.lockExposureDuringRecording)
                    Toggle("Grid", isOn: $capture.showGrid)
                    Toggle("Save to Photos", isOn: $capture.saveToPhotos)
                    if capture.codec == .proRes422HQ {
                        Text("ProRes 4K uses ~6 GB per minute. ProRes 4K60 and Apple Log need a Pro iPhone; unsupported combinations fall back automatically.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section("Teleprompter text") {
                    slider("Font size", $prompter.fontSize, 16...96)
                    slider("Line spacing", $prompter.lineSpacing, 0...40)
                    slider("Side margins", $prompter.horizontalMargin, 0...120)
                    Toggle("Bold", isOn: $prompter.fontWeightBold)
                    Picker("Alignment", selection: $prompter.alignment) {
                        ForEach(PrompterSettings.AlignmentChoice.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    Picker("Text color", selection: $prompter.textColor) {
                        ForEach(PrompterSettings.ColorChoice.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                }

                Section("Scrolling") {
                    slider("Speed", $prompter.speed, 5...400)
                    Toggle("Voice-follow (scroll as you speak)", isOn: $prompter.voiceFollow)
                    Toggle("Start scrolling when recording starts", isOn: $prompter.autoStartScrollWithRecording)
                    Stepper("Countdown: \(prompter.countdownSeconds)s", value: $prompter.countdownSeconds, in: 0...10)
                }

                Section("Layout") {
                    slider("Prompter height", $prompter.prompterHeightFraction, 0.2...0.9)
                    slider("Background opacity", $prompter.backgroundOpacity, 0...1)
                    Toggle("Reading guide", isOn: $prompter.showReadingGuide)
                    slider("Guide position", $prompter.guidePosition, 0.05...0.8)
                    Toggle("Mirror horizontally (beam-splitter rig)", isOn: $prompter.mirrorHorizontal)
                    Toggle("Mirror vertically", isOn: $prompter.mirrorVertical)
                }

                Section("Remote control") {
                    Text("Bluetooth keyboards, page-turners & pedals: Space = play/pause, Return = record, ↑/↓ = jump, ←/→ = speed. Double-tap the text to play/pause; drag to scroll.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onApplyCapture(); dismiss() }
                }
            }
        }
    }

    private func slider(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) {
            HStack { Text(title); Spacer(); Text(r.upperBound <= 1 ? String(format: "%.2f", v.wrappedValue) : "\(Int(v.wrappedValue))").foregroundStyle(.secondary).monospacedDigit() }
            Slider(value: v, in: r)
        }
    }
}
