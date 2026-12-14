# JPTalk

Live lecture captions for macOS. Free, fully local, no internet needed during class.

**How it works**

1. Apple SpeechAnalyzer (built into macOS 26) turns the teacher's voice into text instantly. This text is shown in grey.
2. When a sentence ends, the local Ollama model joins broken pieces, fixes wrong words and picks a colour label.
3. The grey line is replaced by the clean coloured sentence about one second later.

**Colours**

- White = Info
- Blue = Question to the class
- Red = Important / warning / exam hint
- Purple = Task, homework, deadline
- Green = Example

**Who is speaking**

Each sentence gets a name tag. Teacher = gold, Asst. Professor = teal, Students = grey.
A tag ending in "?" means the sentence was too short to check, so the previous speaker was assumed.

To teach the voices, right-click any caption during class and pick who said it.
Two or three sentences per person is enough. Voices are saved for every future class.
Names can be changed in Settings (for example "Student 1" → a real name).

## First-time setup

1. Make sure Xcode (or the Command Line Tools) is installed. If not, run `xcode-select --install`.
2. Pull the AI model once.
   ```
   ollama pull qwen3:8b
   ```
3. Build and open the app.
   ```
   cd ~/Projects/JPTalk
   chmod +x build.sh
   ./build.sh
   ```
4. Allow the microphone when macOS asks.
5. The first Start downloads Apple's Japanese speech model and the voice recognition model (one time only, needs internet).
6. The first build also downloads the FluidAudio library, so it takes a few minutes.

## Daily use

- Open `build/JPTalk.app` (you can drag it into Applications).
- Press **Start** on the floating caption window. It stays on top of every app, even full-screen slides.
- The menu bar icon can show or hide the captions.
- Transcripts are saved automatically in **Documents › JPTalk** when you press Stop.

## Settings (gear icon)

- **Language spoken**. Japanese or English.
- **Course words**. Add technical terms from the PMA7 slides so the AI spells them correctly.
- **Model**. Any Ollama model. Try `qwen3:8b` first. Bigger models are smarter but slower.
- **Translation**. Shows an English line under each Japanese sentence.

## Tips

- A small clip-on or USB microphone near the teacher helps accuracy more than anything else.
- Keep Ollama running before class so the model is already loaded.
