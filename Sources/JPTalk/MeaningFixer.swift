import Foundation

/// Talks to the local Ollama model.
/// Two separate jobs run at the same time for speed:
///   1. fix()       joins broken pieces, fixes wrong words, picks a colour label
///   2. translate() makes the English line
actor MeaningFixer {

    struct Fixed: Decodable {
        let text: String
        let label: String
    }

    private struct Translation: Decodable {
        let english: String
    }

    private struct ChatResponse: Decodable {
        struct Message: Decodable { let content: String }
        let message: Message
    }

    private struct TagsResponse: Decodable {
        struct Model: Decodable { let name: String }
        let models: [Model]
    }

    private enum FixerError: Error {
        case badRequest
        case server(Int)
    }

    private let baseURL = URL(string: "http://127.0.0.1:11434")!

    // MARK: - Load model before class starts

    func warmUp(model: String) async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/generate"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 180
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": model,
            "keep_alive": "3h"
        ])
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func installedModels() async -> [String] {
        do {
            let (data, _) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("api/tags"))
            let tags = try JSONDecoder().decode(TagsResponse.self, from: data)
            return tags.models.map(\.name).sorted()
        } catch {
            return []
        }
    }

    // MARK: - Job 1. Clean the sentence and pick a label

    func fix(raw: String, context: [String], settings: AppSettings) async throws -> Fixed {
        let lectureLanguage = settings.language.hasPrefix("ja") ? "Japanese" : "English"

        let system = """
        You clean up live lecture captions produced by automatic speech recognition.
        The lecture language is \(lectureLanguage).

        Rules
        - Fix recognition mistakes, wrong words, punctuation and broken fragments, using the previous sentences as context.
        - Keep the teacher's meaning exactly. Never add facts or words that were not said.
        - The output text must stay in \(lectureLanguage). Never translate it.
        - Remove filler sounds (えー, あの, um, uh) only when they carry no meaning.

        Choose one label
        - info = normal explanation
        - question = someone asks a question
        - warning = important point, caution, exam hint, "remember this", "be careful"
        - task = homework, assignment, report, deadline, submission or a date to remember
        - example = an example or a case
        """

        let user = """
        Course glossary (correct spellings of course terms): \(settings.glossary.isEmpty ? "none" : settings.glossary)

        Previous sentences:
        \(context.isEmpty ? "(none)" : context.joined(separator: "\n"))

        New fragment to clean:
        \(raw)
        """

        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "text": ["type": "string"],
                "label": ["type": "string", "enum": ["info", "question", "warning", "task", "example"]]
            ],
            "required": ["text", "label"]
        ]

        let content = try await chat(model: settings.model, system: system, user: user, schema: schema, maxTokens: 300)
        return try JSONDecoder().decode(Fixed.self, from: Data(content.utf8))
    }

    // MARK: - Job 2. English translation (runs at the same time as job 1)

    func translate(_ text: String, context: [String], settings: AppSettings) async -> String {
        let fromJapanese = settings.language.hasPrefix("ja")
        let target = fromJapanese ? "English" : "Japanese"
        let source = fromJapanese ? "Japanese" : "English"

        let system = """
        You translate a university lecture from \(source) into \(target), sentence by sentence, for a student.
        Write natural, simple \(target).
        Output \(target) only.\(fromJapanese ? " Never use Chinese characters, Japanese characters or any other language." : "")
        """

        let user = """
        Earlier sentences (for context only, do not translate them):
        \(context.isEmpty ? "(none)" : context.joined(separator: "\n"))

        Translate this sentence:
        \(text)
        """

        let schema: [String: Any] = [
            "type": "object",
            "properties": ["english": ["type": "string"]],
            "required": ["english"]
        ]

        // Try twice. Reject an answer that is not really English (for example Chinese).
        for attempt in 0..<2 {
            let extraRule = attempt == 0 ? "" : "\nIMPORTANT: The answer MUST be in \(target). Your last answer was in the wrong language."
            guard let content = try? await chat(model: settings.model,
                                                system: system + extraRule,
                                                user: user,
                                                schema: schema,
                                                maxTokens: 250),
                  let result = try? JSONDecoder().decode(Translation.self, from: Data(content.utf8)) else {
                continue
            }
            let english = result.english.trimmingCharacters(in: .whitespacesAndNewlines)
            if english.isEmpty { continue }
            if fromJapanese && Self.containsCJK(english) { continue }
            return english
        }
        return ""
    }

    /// True if the text has Chinese characters, hiragana or katakana.
    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x30FF,   // hiragana, katakana
                 0x3400...0x4DBF,   // CJK extension A
                 0x4E00...0x9FFF,   // CJK ideographs (kanji / hanzi)
                 0xF900...0xFAFF,   // CJK compatibility
                 0xFF66...0xFF9F:   // half-width katakana
                return true
            default:
                return false
            }
        }
    }

    // MARK: - Ollama request

    private func chat(model: String, system: String, user: String,
                      schema: [String: Any], maxTokens: Int) async throws -> String {
        var body: [String: Any] = [
            "model": model,
            "stream": false,
            "think": false,          // no "thinking" step, so answers come fast
            "keep_alive": "3h",
            "format": schema,
            "options": ["temperature": 0, "num_predict": maxTokens],
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ]
        ]
        do {
            return try await send(body)
        } catch FixerError.badRequest {
            // Some models do not accept the "think" option. Try again without it.
            body.removeValue(forKey: "think")
            return try await send(body)
        }
    }

    private func send(_ body: [String: Any]) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 400 { throw FixerError.badRequest }
        guard code == 200 else { throw FixerError.server(code) }

        let chat = try JSONDecoder().decode(ChatResponse.self, from: data)
        return chat.message.content
    }
}
