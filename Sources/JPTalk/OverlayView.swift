import SwiftUI
import AppKit

/// The caption window. Calm and simple, like Apple Notes.
struct OverlayView: View {
    @ObservedObject var store: CaptionStore
    @AppStorage(AppSettings.Key.fontSize) private var fontSize: Double = 18
    @AppStorage(AppSettings.Key.showTranslation) private var showTranslation = true

    var body: some View {
        captions
            .frame(minWidth: 420, minHeight: 200)
            .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Captions

    private var captions: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if store.lines.isEmpty && store.liveText.isEmpty {
                        Text(store.isRunning ? "Listening…" : "Press Start to begin live captions.")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }

                    ForEach(store.lines) { line in
                        LineView(line: line,
                                 speaker: store.speakerName(for: line),
                                 fontSize: fontSize,
                                 showTranslation: showTranslation)
                            .contextMenu {
                                Text("Who said this?")
                                ForEach(store.voices) { voice in
                                    Button(voice.isLearned ? voice.name : "\(voice.name) (new)") {
                                        store.teach(lineID: line.id, voiceID: voice.id)
                                    }
                                }
                            }
                    }

                    if !store.liveText.isEmpty {
                        Text(store.liveText)
                            .font(.system(size: fontSize))
                            .foregroundStyle(.tertiary)
                            .lineSpacing(fontSize * 0.3)
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .onChange(of: store.scrollToken) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }
}

/// One sentence: a small "Teacher · Task" line, the Japanese, then the English.
struct LineView: View {
    let line: CaptionLine
    let speaker: String?
    let fontSize: Double
    let showTranslation: Bool

    private var speakerColor: Color {
        switch line.speakerID {
        case "teacher": return .orange
        case "assistant": return .teal
        default: return .secondary
        }
    }

    private var labelColor: Color {
        switch line.label {
        case .info: return .secondary
        case .question: return .blue
        case .warning: return .red
        case .task: return .purple
        case .example: return .green
        }
    }

    private var showLabel: Bool {
        line.state == .done && line.label != .info
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if speaker != nil || showLabel {
                HStack(spacing: 5) {
                    if let speaker {
                        Text(line.speakerGuessed ? "\(speaker)?" : speaker)
                            .foregroundStyle(speakerColor)
                    }
                    if speaker != nil && showLabel {
                        Text("·").foregroundStyle(.tertiary)
                    }
                    if showLabel {
                        Text(line.label.title)
                            .foregroundStyle(labelColor)
                    }
                }
                .font(.system(size: 11, weight: .semibold))
            }

            Text(line.text)
                .font(.system(size: fontSize))
                .foregroundStyle(line.state == .fixing ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineSpacing(fontSize * 0.3)
                .textSelection(.enabled)

            if showTranslation && !line.translation.isEmpty {
                Text(line.translation)
                    .font(.system(size: max(12, fontSize * 0.78)))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Buttons that sit in the window's title bar, on the right.
struct TitlebarControls: View {
    @ObservedObject var store: CaptionStore
    @AppStorage(AppSettings.Key.fontSize) private var fontSize: Double = 18
    @AppStorage(AppSettings.Key.showTranslation) private var showTranslation = true

    var body: some View {
        HStack(spacing: 8) {
            if store.isRunning {
                HStack(spacing: 5) {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                    Text("Listening")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            // English translation on / off (speech bubble)
            Button {
                showTranslation.toggle()
            } label: {
                Image(systemName: showTranslation ? "character.bubble.fill" : "character.bubble")
                    .font(.system(size: 14))
                    .foregroundStyle(showTranslation ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(showTranslation ? "Hide English translation" : "Show English translation")

            // Start / Stop
            Button {
                store.toggle()
            } label: {
                Label(store.isRunning ? "Stop" : "Start",
                      systemImage: store.isRunning ? "stop.fill" : "mic.fill")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(store.isRunning ? .red : .accentColor)

            Menu {
                Button("Bigger text") { fontSize = min(40, fontSize + 2) }
                Button("Smaller text") { fontSize = max(12, fontSize - 2) }
                Divider()
                Button("Save transcript") { store.saveTranscript() }
                Button("Open transcripts folder") { store.openTranscriptsFolder() }
                Button("Clear captions") { store.clear() }
                Divider()
                Button("Settings…") { SettingsWindowController.shared.show() }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.trailing, 10)
        .frame(height: 28)
    }
}
