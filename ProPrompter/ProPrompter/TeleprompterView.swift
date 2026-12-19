import SwiftUI
import QuartzCore

/// Drives smooth, frame-synced scrolling (ProMotion 120 Hz aware).
final class ScrollDriver: ObservableObject {
    @Published var offset: CGFloat = 0
    @Published var isPlaying = false
    var speed: CGFloat = 60
    var maxOffset: CGFloat = .greatestFiniteMagnitude
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    func play() {
        guard !isPlaying else { return }
        isPlaying = true
        last = 0
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }
    func pause() { isPlaying = false; link?.invalidate(); link = nil }
    func toggle() { isPlaying ? pause() : play() }
    func reset() { pause(); offset = 0 }
    func nudge(_ d: CGFloat) { offset = min(max(0, offset + d), maxOffset) }

    @objc private func tick(_ l: CADisplayLink) {
        if last == 0 { last = l.timestamp; return }
        let dt = l.targetTimestamp - last
        last = l.targetTimestamp
        offset = min(offset + speed * dt, maxOffset)
        if offset >= maxOffset { pause() }
    }
}

struct TeleprompterView: View {
    let text: String
    @Binding var settings: PrompterSettings
    @ObservedObject var driver: ScrollDriver
    /// When voice-follow is on, the fraction (0...1) of words spoken.
    var voiceProgress: Double?

    @State private var contentHeight: CGFloat = 1
    @State private var dragStart: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let guideY = geo.size.height * settings.guidePosition
            ZStack(alignment: .top) {
                Color.black.opacity(settings.backgroundOpacity)

                Text(text)
                    .font(.system(size: settings.fontSize, weight: settings.fontWeightBold ? .bold : .regular))
                    .lineSpacing(settings.lineSpacing)
                    .multilineTextAlignment(settings.alignment.text)
                    .foregroundStyle(settings.textColor.color)
                    .frame(maxWidth: .infinity, alignment: settings.alignment == .center ? .center : .leading)
                    .padding(.horizontal, settings.horizontalMargin)
                    .padding(.top, guideY)
                    .padding(.bottom, geo.size.height)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: HeightKey.self, value: g.size.height)
                    })
                    .offset(y: -driver.offset)

                if settings.showReadingGuide {
                    HStack(spacing: 0) {
                        Image(systemName: "arrowtriangle.right.fill").foregroundStyle(.red)
                        Rectangle().fill(.red.opacity(0.35)).frame(height: 2)
                        Image(systemName: "arrowtriangle.left.fill").foregroundStyle(.red)
                    }
                    .font(.system(size: 14))
                    .offset(y: guideY + settings.fontSize * 0.5 - 7)
                    .allowsHitTesting(false)
                }

                // Fade edges for readability
                VStack {
                    LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                    Spacer()
                    LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).frame(height: 40)
                }
                .allowsHitTesting(false)
            }
            .clipped()
            .scaleEffect(x: settings.mirrorHorizontal ? -1 : 1, y: settings.mirrorVertical ? -1 : 1)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { v in
                        if dragStart == nil { dragStart = driver.offset }
                        let dir: CGFloat = settings.mirrorVertical ? 1 : -1
                        driver.offset = min(max(0, (dragStart ?? 0) + dir * v.translation.height), driver.maxOffset)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .onTapGesture(count: 2) { driver.toggle() }
            .onPreferenceChange(HeightKey.self) { h in
                contentHeight = h
                driver.maxOffset = max(0, h - geo.size.height)
            }
            .onChange(of: voiceProgress) { _, p in
                guard let p else { return }
                let textHeight = max(1, contentHeight - geo.size.height - guideY)
                let target = CGFloat(p) * textHeight
                withAnimation(.easeOut(duration: 0.35)) { driver.offset = min(max(driver.offset, target), driver.maxOffset) }
            }
            .onChange(of: settings.speed) { _, s in driver.speed = s }
            .onAppear { driver.speed = settings.speed }
        }
    }

    private struct HeightKey: PreferenceKey {
        static var defaultValue: CGFloat = 1
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }
}
