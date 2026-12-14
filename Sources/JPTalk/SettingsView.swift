import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: CaptionStore

    @AppStorage(AppSettings.Key.language) private var language = AppSettings.defaultLanguage
    @AppStorage(AppSettings.Key.model) private var model = AppSettings.defaultModel
    @AppStorage(AppSettings.Key.useAI) private var useAI = true
    @AppStorage(AppSettings.Key.showTranslation) private var showTranslation = true
    @AppStorage(AppSettings.Key.glossary) private var glossary = ""
    @AppStorage(AppSettings.Key.fontSize) private var fontSize: Double = 18
    @AppStorage(AppSettings.Key.useSpeakers) private var useSpeakers = true

    @State private var installed: [String] = []

    var body: some View {
        Form {
            Section("Lecture") {
                Picker("Language spoken", selection: $language) {
                    Text("Japanese").tag("ja-JP")
                    Text("English").tag("en-US")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Course words (glossary)")
                    TextEditor(text: $glossary)
                        .font(.body)
                        .frame(height: 70)
                    Text("Technical terms from the slides, separated by commas. The AI uses them to correct wrong words.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("AI meaning fixer (Ollama)") {
                Toggle("Fix sentences and add colour labels", isOn: $useAI)
                HStack {
                    TextField("Model", text: $model)
                    Menu("Installed") {
                        if installed.isEmpty {
                            Text("No models found. Is Ollama running?")
                        }
                        ForEach(installed, id: \.self) { name in
                            Button(name) { model = name }
                        }
                    }
                    .frame(width: 110)
                }
                Toggle("Show English translation under each sentence", isOn: $showTranslation)
            }

            Section("Who is speaking") {
                Toggle("Show speaker names", isOn: $useSpeakers)
                Text("To teach a voice, right-click a caption during class and choose who said it. Do this 2 or 3 times per person. Voices are saved for the next class.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(store.voices) { voice in
                    HStack {
                        TextField("Name", text: Binding(
                            get: { voice.name },
                            set: { store.renameVoice(voice.id, to: $0) }
                        ))
                        Text(voice.isLearned ? "learned (\(voice.clips))" : "not learned yet")
                            .font(.caption)
                            .foregroundStyle(voice.isLearned ? Color.green : Color.secondary)
                            .frame(width: 110, alignment: .trailing)
                        Button("Forget") { store.forgetVoice(voice.id) }
                            .disabled(!voice.isLearned)
                    }
                }
            }

            Section("Display") {
                LabeledContent("Text size") {
                    Slider(value: $fontSize, in: 12...44)
                }
            }

            Section("Colour meaning") {
                ForEach(CaptionLabel.allCases, id: \.self) { label in
                    HStack {
                        RoundedRectangle(cornerRadius: 2).fill(label.color).frame(width: 14, height: 14)
                        Text(label.title)
                    }
                }
            }

            Text("Language and model changes apply the next time Start is pressed.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 760)
        .task {
            installed = await store.installedModels()
        }
    }
}
