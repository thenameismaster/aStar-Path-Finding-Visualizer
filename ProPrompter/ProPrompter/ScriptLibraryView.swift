import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ScriptLibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Script.updatedAt, order: .reverse) private var scripts: [Script]
    @State private var search = ""
    @State private var importing = false
    @State private var recordScript: Script?
    @State private var prompterScript: Script?

    private var filtered: [Script] {
        search.isEmpty ? scripts : scripts.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.body.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { s in
                    NavigationLink { ScriptEditorView(script: s, onRecord: { recordScript = s }, onPrompt: { prompterScript = s }) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.title).font(.headline)
                            Text(s.body).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
                            Text("\(s.wordCount) words · ~\(Int(s.readTime(wpm: 150) / 60 + 0.5)) min")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button { recordScript = s } label: { Label("Record", systemImage: "record.circle") }.tint(.red)
                    }
                }
                .onDelete { idx in idx.map { filtered[$0] }.forEach(context.delete) }
            }
            .overlay {
                if scripts.isEmpty {
                    ContentUnavailableView("No scripts yet", systemImage: "text.alignleft",
                                           description: Text("Tap + to write a script or import a text file."))
                }
            }
            .searchable(text: $search)
            .navigationTitle("ProPrompter")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { importing = true } label: { Image(systemName: "square.and.arrow.down") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        let s = Script(title: "New Script", body: "")
                        context.insert(s)
                    } label: { Image(systemName: "plus") }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .rtf, .utf8PlainText], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls {
                    guard url.startAccessingSecurityScopedResource() else { continue }
                    defer { url.stopAccessingSecurityScopedResource() }
                    var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                    if url.pathExtension.lowercased() == "rtf", let data = try? Data(contentsOf: url),
                       let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                        text = attr.string
                    }
                    context.insert(Script(title: url.deletingPathExtension().lastPathComponent, body: text))
                }
            }
            .fullScreenCover(item: $recordScript) { RecordView(script: $0) }
            .fullScreenCover(item: $prompterScript) { PrompterOnlyView(script: $0) }
        }
    }
}

struct ScriptEditorView: View {
    @Bindable var script: Script
    var onRecord: () -> Void
    var onPrompt: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TextField("Title", text: $script.title)
                .font(.title2.bold())
                .padding()
            Divider()
            TextEditor(text: $script.body)
                .font(.body)
                .padding(.horizontal, 12)
            HStack {
                Text("\(script.wordCount) words · ~\(Int(script.readTime(wpm: 150))) s at 150 wpm")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding()
        }
        .onChange(of: script.body) { _, _ in script.updatedAt = .now }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: script.body)
                Button(action: onPrompt) { Image(systemName: "text.viewfinder") }
                Button(action: onRecord) { Image(systemName: "record.circle").foregroundStyle(.red) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Teleprompter without the camera — for use with an external camera or a beam-splitter rig.
struct PrompterOnlyView: View {
    let script: Script
    @Environment(\.dismiss) private var dismiss
    @StateObject private var driver = ScrollDriver()
    @StateObject private var voice = VoiceFollower()
    @State private var prompter = PrompterSettings.load()
    @State private var capture = CaptureSettings.load()
    @State private var showSettings = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TeleprompterView(text: script.body, settings: $prompter, driver: driver,
                             voiceProgress: prompter.voiceFollow ? Double(voice.currentWordIndex) / Double(max(1, script.wordCount)) : nil)
                .ignoresSafeArea()
            HStack(spacing: 20) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                Spacer()
                Button { driver.reset(); voice.reset() } label: { Image(systemName: "backward.end.fill") }
                Button { prompter.speed = max(5, prompter.speed - 10) } label: { Image(systemName: "tortoise.fill") }
                Button {
                    if prompter.voiceFollow { voice.isRunning ? voice.stop() : voice.start() } else { driver.toggle() }
                } label: { Image(systemName: (driver.isPlaying || voice.isRunning) ? "pause.fill" : "play.fill") }
                Button { prompter.speed = min(400, prompter.speed + 10) } label: { Image(systemName: "hare.fill") }
                Spacer()
                Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
            }
            .font(.title3).foregroundStyle(.white)
            .padding().background(.ultraThinMaterial, in: Capsule()).padding()
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .statusBarHidden()
        .focusable().focused($focused)
        .onKeyPress(.space) { driver.toggle(); return .handled }
        .onKeyPress(.downArrow) { driver.nudge(prompter.fontSize * 3); return .handled }
        .onKeyPress(.upArrow) { driver.nudge(-prompter.fontSize * 3); return .handled }
        .onAppear { focused = true; voice.prepare(script: script.body); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { voice.stop(); driver.pause(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: prompter) { _, p in p.save() }
        .sheet(isPresented: $showSettings) {
            SettingsView(prompter: $prompter, capture: $capture) { capture.save() }
        }
    }
}
