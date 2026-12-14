import SwiftUI
import AppKit
import AVFoundation

// MARK: - Colour labels

enum CaptionLabel: String, CaseIterable {
    case info, question, warning, task, example

    var title: String {
        switch self {
        case .info: return "Info"
        case .question: return "Question"
        case .warning: return "Important"
        case .task: return "Task"
        case .example: return "Example"
        }
    }

    var color: Color {
        switch self {
        case .info: return Color.white
        case .question: return Color(red: 0.45, green: 0.75, blue: 1.00)
        case .warning: return Color(red: 1.00, green: 0.45, blue: 0.40)
        case .task: return Color(red: 0.80, green: 0.60, blue: 1.00)
        case .example: return Color(red: 0.45, green: 0.90, blue: 0.55)
        }
    }
}

// MARK: - One caption line

struct CaptionLine: Identifiable {
    enum State { case fixing, done, raw }

    let id = UUID()
    let raw: String
    var text: String
    var translation: String = ""
    var label: CaptionLabel = .info
    var state: State
    let time = Date()
    var speakerID: String? = nil          // who said it (voice profile id)
    var speakerGuessed = false            // true when copied from the previous line
    var voiceEmbedding: [Float]? = nil    // kept so the line can be used to teach a voice
}

// MARK: - Settings (saved automatically)

struct AppSettings {
    enum Key {
        static let language = "language"
        static let model = "model"
        static let useAI = "useAI"
        static let showTranslation = "showTranslation"
        static let glossary = "glossary"
        static let fontSize = "fontSize"
        static let opacity = "opacity"
        static let useSpeakers = "useSpeakers"
    }

    static let defaultLanguage = "ja-JP"
    static let defaultModel = "qwen3:8b"

    var language: String
    var model: String
    var useAI: Bool
    var showTranslation: Bool
    var glossary: String
    var useSpeakers: Bool

    static var current: AppSettings {
        let d = UserDefaults.standard
        let savedModel = d.string(forKey: Key.model) ?? ""
        return AppSettings(
            language: d.string(forKey: Key.language) ?? defaultLanguage,
            model: savedModel.isEmpty ? defaultModel : savedModel,
            useAI: (d.object(forKey: Key.useAI) as? Bool) ?? true,
            showTranslation: (d.object(forKey: Key.showTranslation) as? Bool) ?? true,
            glossary: d.string(forKey: Key.glossary) ?? "",
            useSpeakers: (d.object(forKey: Key.useSpeakers) as? Bool) ?? true
        )
    }
}

// MARK: - Main app state

@MainActor
final class CaptionStore: ObservableObject {
    static let shared = CaptionStore()

    @Published var lines: [CaptionLine] = []
    @Published var volatileText = ""
    @Published var pendingText = ""
    @Published var isRunning = false
    @Published var status = "Ready. Press Start."
    @Published var scrollToken = 0
    @Published var overlayVisible = true
    @Published var voices: [VoiceProfile] = []

    private let engine = SpeechEngine()
    private let fixer = MeaningFixer()
    private let voiceID = VoiceID()
    private var silenceTask: Task<Void, Never>?
    private var sessionLanguage = AppSettings.defaultLanguage
    private var sessionStart = Date()
    private var lastVoiceIndex = 0

    /// How close a voice must be to count as a match (smaller = stricter).
    private let voiceMatchLimit: Float = 0.55

    init() {
        loadVoices()
        // One-time: switch the English translation on, even if an older version saved it as off
        let d = UserDefaults.standard
        if !d.bool(forKey: "translationDefaultV2") {
            d.set(true, forKey: AppSettings.Key.showTranslation)
            d.set(true, forKey: "translationDefaultV2")
        }
    }

    private var isJapanese: Bool { sessionLanguage.hasPrefix("ja") }
    private var joiner: String { isJapanese ? "" : " " }

    /// Grey text that is still being spoken.
    var liveText: String {
        [pendingText, volatileText].filter { !$0.isEmpty }.joined(separator: joiner)
    }

    // MARK: Start / stop

    func toggle() {
        isRunning ? stop() : start()
    }

    func start() {
        guard !isRunning else { return }
        let settings = AppSettings.current
        isRunning = true
        sessionLanguage = settings.language
        sessionStart = Date()
        status = "Starting…"

        Task {
            let micAllowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard micAllowed else {
                status = "Microphone blocked. Allow JPTalk in System Settings › Privacy & Security › Microphone."
                isRunning = false
                return
            }

            if settings.useAI {
                Task {
                    let ok = await fixer.warmUp(model: settings.model)
                    if !ok {
                        status = "Ollama model \(settings.model) not reachable. Showing raw text."
                    }
                }
            }

            if settings.useSpeakers {
                Task {
                    do {
                        try await voiceID.prepare()
                    } catch {
                        status = "Speaker recognition could not load. \(error.localizedDescription)"
                    }
                }
            }

            do {
                try await engine.start(
                    localeID: settings.language,
                    onEvent: { [weak self] event in self?.handle(event) },
                    onStatus: { [weak self] message in self?.status = message }
                )
                lastVoiceIndex = engine.voiceBuffer.currentIndex
                status = "Listening (\(isJapanese ? "Japanese" : "English"))"
            } catch {
                status = "Could not start. \(error.localizedDescription)"
                isRunning = false
                await engine.stop()
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        status = "Stopping…"
        silenceTask?.cancel()

        Task {
            await engine.stop()
            try? await Task.sleep(for: .milliseconds(300))
            volatileText = ""
            flush()
            status = "Stopped. Transcript saved in Documents › JPTalk."
            try? await Task.sleep(for: .seconds(3))   // let the last AI fix finish
            saveTranscript()
        }
    }

    func clear() {
        lines.removeAll()
        pendingText = ""
        volatileText = ""
        scrollToken += 1
    }

    // MARK: Speech events

    private func handle(_ event: SpeechEvent) {
        switch event {
        case .volatile(let text):
            volatileText = text
        case .final(let text):
            volatileText = ""
            let piece = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                pendingText = pendingText.isEmpty ? piece : pendingText + joiner + piece
            }
            if endsSentence(pendingText) || pendingText.count > (isJapanese ? 90 : 220) {
                flush()
            }
        }
        scrollToken += 1
        scheduleSilenceFlush()
    }

    private func endsSentence(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return "。．.？?！!".contains(last)
    }

    /// If the teacher pauses, send what we have so far.
    private func scheduleSilenceFlush() {
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    // MARK: Send a sentence to the AI

    private func flush() {
        let raw = pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingText = ""
        guard !raw.isEmpty else { return }

        let settings = AppSettings.current
        let line = CaptionLine(raw: raw, text: raw, state: settings.useAI ? .fixing : .raw)
        let context = Array(lines.suffix(3).map(\.text))
        let previousSpeaker = lines.last?.speakerID
        lines.append(line)
        scrollToken += 1
        let id = line.id

        // Audio spoken since the previous sentence (at most 12 seconds)
        let end = engine.voiceBuffer.currentIndex
        let start = max(lastVoiceIndex, end - 12 * VoiceAudioBuffer.sampleRate)
        lastVoiceIndex = end

        if settings.useSpeakers {
            let audio = engine.voiceBuffer.slice(from: start, to: end)
            identifySpeaker(lineID: id, audio: audio, previousSpeaker: previousSpeaker)
        }

        guard settings.useAI else { return }

        // Job 1. Clean the sentence and pick a label
        Task {
            do {
                let result = try await fixer.fix(raw: raw, context: context, settings: settings)
                update(id) { line in
                    let cleaned = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    line.text = cleaned.isEmpty ? raw : cleaned
                    line.label = CaptionLabel(rawValue: result.label) ?? .info
                    line.state = .done
                }
            } catch {
                update(id) { $0.state = .raw }
                status = "AI fixer offline (is Ollama running?). Showing raw text."
            }
        }

        // Job 2. English translation, at the same time (not waiting for job 1)
        Task {
            let english = await fixer.translate(raw, context: context, settings: settings)
            if !english.isEmpty {
                update(id) { $0.translation = english }
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout CaptionLine) -> Void) {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
        change(&lines[index])
        scrollToken += 1
    }

    // MARK: Who is speaking

    private func identifySpeaker(lineID: UUID, audio: [Float], previousSpeaker: String?) {
        Task {
            let embedding = try? await voiceID.embedding(for: audio)
            update(lineID) { line in
                line.voiceEmbedding = embedding
                if let embedding, let match = bestMatch(for: embedding) {
                    line.speakerID = match
                    line.speakerGuessed = false
                } else if embedding == nil, let previousSpeaker {
                    // Too short to tell, so assume the same person kept talking
                    line.speakerID = previousSpeaker
                    line.speakerGuessed = true
                }
            }
        }
    }

    private func bestMatch(for embedding: [Float]) -> String? {
        var best: (id: String, distance: Float)?
        for voice in voices {
            guard let saved = voice.embedding else { continue }
            let d = VoiceMath.distance(saved, embedding)
            if best == nil || d < best!.distance {
                best = (voice.id, d)
            }
        }
        guard let best, best.distance < voiceMatchLimit else { return nil }
        return best.id
    }

    func speakerName(for line: CaptionLine) -> String? {
        guard let id = line.speakerID else { return nil }
        return voices.first(where: { $0.id == id })?.name
    }

    /// Right-click "This is Teacher" etc. Teaches the voice and fixes the label.
    func teach(lineID: UUID, voiceID profileID: String) {
        guard let lineIndex = lines.firstIndex(where: { $0.id == lineID }) else { return }
        lines[lineIndex].speakerID = profileID
        lines[lineIndex].speakerGuessed = false

        guard let embedding = lines[lineIndex].voiceEmbedding,
              let voiceIndex = voices.firstIndex(where: { $0.id == profileID }) else {
            status = "That sentence was too short to learn the voice. Try a longer one."
            return
        }
        let voice = voices[voiceIndex]
        voices[voiceIndex].embedding = VoiceMath.merge(voice.embedding, clips: voice.clips, with: embedding)
        voices[voiceIndex].clips += 1
        saveVoices()
        status = "Learned \(voice.name)'s voice (\(voices[voiceIndex].clips) samples)."

        // Re-check recent unlabelled lines with the improved voice
        for i in lines.indices where lines[i].speakerID == nil || lines[i].speakerGuessed {
            if let e = lines[i].voiceEmbedding, let match = bestMatch(for: e) {
                lines[i].speakerID = match
                lines[i].speakerGuessed = false
            }
        }
        scrollToken += 1
    }

    func renameVoice(_ id: String, to name: String) {
        guard let i = voices.firstIndex(where: { $0.id == id }) else { return }
        voices[i].name = name
        saveVoices()
    }

    func forgetVoice(_ id: String) {
        guard let i = voices.firstIndex(where: { $0.id == id }) else { return }
        voices[i].embedding = nil
        voices[i].clips = 0
        saveVoices()
    }

    private var voicesFile: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JPTalk", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("voices.json")
    }

    private func loadVoices() {
        if let data = try? Data(contentsOf: voicesFile),
           let saved = try? JSONDecoder().decode([VoiceProfile].self, from: data),
           !saved.isEmpty {
            voices = saved
        } else {
            voices = VoiceProfile.defaults
        }
    }

    private func saveVoices() {
        if let data = try? JSONEncoder().encode(voices) {
            try? data.write(to: voicesFile, options: .atomic)
        }
    }

    // MARK: Models

    func installedModels() async -> [String] {
        await fixer.installedModels()
    }

    // MARK: Transcript files

    var transcriptsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JPTalk", isDirectory: true)
    }

    func saveTranscript() {
        guard !lines.isEmpty else { return }
        let fileStamp = DateFormatter()
        fileStamp.dateFormat = "yyyy-MM-dd HHmm"
        let timeStamp = DateFormatter()
        timeStamp.dateFormat = "HH:mm:ss"

        var text = "# JPTalk transcript\n\n\(fileStamp.string(from: sessionStart))\n\n"
        for line in lines {
            let tag = line.label == .info ? "" : " **\(line.label.title)**"
            let who = speakerName(for: line).map { " \($0) ›" } ?? ""
            text += "- [\(timeStamp.string(from: line.time))]\(who)\(tag) \(line.text)\n"
            if !line.translation.isEmpty {
                text += "  - \(line.translation)\n"
            }
        }

        do {
            try FileManager.default.createDirectory(at: transcriptsFolder, withIntermediateDirectories: true)
            let file = transcriptsFolder.appendingPathComponent("JPTalk \(fileStamp.string(from: sessionStart)).md")
            try text.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            status = "Could not save transcript. \(error.localizedDescription)"
        }
    }

    func openTranscriptsFolder() {
        try? FileManager.default.createDirectory(at: transcriptsFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(transcriptsFolder)
    }
}
