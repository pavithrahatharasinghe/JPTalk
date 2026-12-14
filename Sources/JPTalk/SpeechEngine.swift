import AVFoundation
import Speech

/// What the speech engine sends back while the teacher talks.
enum SpeechEvent {
    /// Quick guess that may still change (shown in grey).
    case volatile(String)
    /// Locked-in text for a finished phrase.
    case final(String)
}

enum SpeechEngineError: LocalizedError {
    case notAvailable
    case unsupportedLanguage(String)
    case noAudioFormat
    case micUnavailable

    var errorDescription: String? {
        switch self {
        case .notAvailable:
            return "Apple on-device speech recognition is not available on this Mac."
        case .unsupportedLanguage(let id):
            return "The language \(id) is not supported by Apple speech recognition."
        case .noAudioFormat:
            return "Could not find an audio format for the speech model."
        case .micUnavailable:
            return "No microphone input was found."
        }
    }
}

/// Listens to the microphone and turns speech into text with Apple SpeechAnalyzer (fully on-device).
final class SpeechEngine {
    /// Recent audio kept for "who is speaking".
    let voiceBuffer = VoiceAudioBuffer()

    private let audioEngine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var inputBuilder: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?

    func start(localeID: String,
               onEvent: @escaping @MainActor (SpeechEvent) -> Void,
               onStatus: @escaping @MainActor (String) -> Void) async throws {

        guard SpeechTranscriber.isAvailable else { throw SpeechEngineError.notAvailable }

        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            throw SpeechEngineError.unsupportedLanguage(localeID)
        }

        // volatileResults = instant grey text, fastResults = lowest delay
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: []
        )

        // Download the language model the first time only
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            await onStatus("Downloading the speech model (first time only)…")
            try await request.downloadAndInstall()
        }

        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechEngineError.noAudioFormat
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber], options: nil)
        self.analyzer = analyzer
        try await analyzer.prepareToAnalyze(in: analyzerFormat)

        let (stream, builder) = AsyncStream.makeStream(of: AnalyzerInput.self)
        inputBuilder = builder

        // Read results as they arrive
        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    if result.isFinal {
                        await onEvent(.final(text))
                    } else {
                        await onEvent(.volatile(text))
                    }
                }
            } catch is CancellationError {
                // normal stop
            } catch {
                await onStatus("Speech error: \(error.localizedDescription)")
            }
        }

        try await analyzer.start(inputSequence: stream)
        try startMicrophone(into: builder, analyzerFormat: analyzerFormat)
    }

    func stop() async {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        inputBuilder?.finish()
        inputBuilder = nil
        if let analyzer {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        analyzer = nil
        resultsTask = nil
    }

    // MARK: - Microphone

    private func startMicrophone(into builder: AsyncStream<AnalyzerInput>.Continuation,
                                 analyzerFormat: AVAudioFormat) throws {
        let input = audioEngine.inputNode
        let micFormat = input.outputFormat(forBus: 0)

        guard micFormat.sampleRate > 0,
              let converter = AVAudioConverter(from: micFormat, to: analyzerFormat) else {
            throw SpeechEngineError.micUnavailable
        }
        converter.primeMethod = .none

        // Second copy of the audio, 16 kHz mono, for speaker recognition
        guard let voiceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                              sampleRate: Double(VoiceAudioBuffer.sampleRate),
                                              channels: 1,
                                              interleaved: false),
              let voiceConverter = AVAudioConverter(from: micFormat, to: voiceFormat) else {
            throw SpeechEngineError.micUnavailable
        }
        voiceConverter.primeMethod = .none
        let voiceBuffer = self.voiceBuffer
        voiceBuffer.reset()

        input.removeTap(onBus: 0)
        // Small buffer = less delay
        input.installTap(onBus: 0, bufferSize: 1024, format: micFormat) { buffer, _ in
            if let converted = Self.convert(buffer, using: converter, to: analyzerFormat) {
                builder.yield(AnalyzerInput(buffer: converted))
            }
            if let voice = Self.convert(buffer, using: voiceConverter, to: voiceFormat),
               let channel = voice.floatChannelData?[0] {
                voiceBuffer.append(UnsafeBufferPointer(start: channel, count: Int(voice.frameLength)))
            }
        }

        audioEngine.prepare()
        try audioEngine.start()
    }

    /// Converts microphone audio (usually 48 kHz) into the format the speech model wants.
    private static func convert(_ buffer: AVAudioPCMBuffer,
                                using converter: AVAudioConverter,
                                to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }

        var delivered = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if delivered {
                inputStatus.pointee = .noDataNow
                return nil
            }
            delivered = true
            inputStatus.pointee = .haveData
            return buffer
        }

        if status == .error || output.frameLength == 0 {
            return nil
        }
        return output
    }
}
