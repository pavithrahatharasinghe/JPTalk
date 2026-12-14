import Foundation
import FluidAudio

// MARK: - One person's saved voice

struct VoiceProfile: Codable, Identifiable, Equatable {
    var id: String          // fixed id, e.g. "teacher", "student1"
    var name: String        // shown on screen, can be renamed
    var embedding: [Float]? // the learned "voice fingerprint"
    var clips: Int          // how many sentences were used to learn it

    var isLearned: Bool { embedding != nil }

    /// Default people in the PMA7 class.
    static let defaults: [VoiceProfile] = [
        VoiceProfile(id: "teacher", name: "Teacher", embedding: nil, clips: 0),
        VoiceProfile(id: "assistant", name: "Asst. Professor", embedding: nil, clips: 0),
        VoiceProfile(id: "student1", name: "Student 1", embedding: nil, clips: 0),
        VoiceProfile(id: "student2", name: "Student 2", embedding: nil, clips: 0),
        VoiceProfile(id: "student3", name: "Student 3", embedding: nil, clips: 0),
        VoiceProfile(id: "student4", name: "Student 4", embedding: nil, clips: 0),
        VoiceProfile(id: "student5", name: "Student 5", embedding: nil, clips: 0)
    ]
}

// MARK: - Recent microphone audio (16 kHz) kept for speaker recognition

final class VoiceAudioBuffer: @unchecked Sendable {
    static let sampleRate = 16_000

    private let lock = NSLock()
    private var samples: [Float] = []
    private var firstIndex = 0                     // absolute index of samples[0]
    private let keep = 40 * VoiceAudioBuffer.sampleRate

    /// Absolute position of the newest sample.
    var currentIndex: Int {
        lock.withLock { firstIndex + samples.count }
    }

    func append(_ new: UnsafeBufferPointer<Float>) {
        lock.withLock {
            samples.append(contentsOf: new)
            // Trim old audio in batches, not on every call
            if samples.count > keep + 5 * VoiceAudioBuffer.sampleRate {
                let drop = samples.count - keep
                samples.removeFirst(drop)
                firstIndex += drop
            }
        }
    }

    func slice(from start: Int, to end: Int) -> [Float] {
        lock.withLock {
            let a = max(start, firstIndex) - firstIndex
            let b = min(end, firstIndex + samples.count) - firstIndex
            guard b > a else { return [] }
            return Array(samples[a..<b])
        }
    }

    func reset() {
        lock.withLock {
            samples.removeAll()
            firstIndex = 0
        }
    }
}

// MARK: - Turns audio into a voice fingerprint (fully local, FluidAudio)

actor VoiceID {
    private var diarizer: DiarizerManager?

    /// Downloads the voice model the first time, then keeps it loaded.
    func prepare() async throws {
        _ = try await loadDiarizer()
    }

    /// Returns a voice fingerprint for a piece of speech, or nil if the speech is too short.
    func embedding(for samples: [Float]) async throws -> [Float]? {
        // Need at least about 1 second of speech
        guard samples.count >= VoiceAudioBuffer.sampleRate else { return nil }
        let diarizer = try await loadDiarizer()

        // The model works on 10-second windows, so short clips are repeated to fill it
        let window = 10 * VoiceAudioBuffer.sampleRate
        var padded = samples
        while padded.count < window {
            padded.append(contentsOf: samples.prefix(window - padded.count))
        }
        if padded.count > window {
            padded = Array(padded.suffix(window))
        }

        let vector = try await diarizer.extractSpeakerEmbedding(from: padded)
        return VoiceMath.normalized(vector)
    }

    private func loadDiarizer() async throws -> DiarizerManager {
        if let diarizer { return diarizer }
        let models = try await DiarizerModels.downloadIfNeeded()
        let manager = DiarizerManager()
        manager.initialize(models: models)
        diarizer = manager
        return manager
    }
}

// MARK: - Small maths helpers

enum VoiceMath {
    static func normalized(_ v: [Float]) -> [Float] {
        let length = sqrt(v.reduce(0) { $0 + $1 * $1 })
        guard length > 0 else { return v }
        return v.map { $0 / length }
    }

    /// 0 = same voice, 2 = completely different
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 2 }
        var dot: Float = 0
        for i in 0..<a.count { dot += a[i] * b[i] }
        return 1 - dot
    }

    /// Mixes a new clip into a saved voice so it gets more accurate over time.
    static func merge(_ old: [Float]?, clips: Int, with new: [Float]) -> [Float] {
        guard let old, old.count == new.count, clips > 0 else { return new }
        let weight = Float(clips)
        let mixed = zip(old, new).map { ($0 * weight + $1) / (weight + 1) }
        return normalized(mixed)
    }
}
