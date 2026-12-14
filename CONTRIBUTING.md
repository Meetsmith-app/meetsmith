# Contributing to Meetsmith

Thanks for helping. Bug reports, translations, docs and code are all welcome.

## Before you start

- For a bug, open an issue with your macOS version, the AI option you use and the steps that show it.
- For a bigger change, open an issue or a discussion first so we can agree on the shape together.

## Build and test

You need macOS 26 and Xcode 26.

```bash
swift build
MEETSMITH_LANGUAGE=he swift test
scripts/build-app.sh debug && open build/Meetsmith.app
```

The test fixtures are in Hebrew, which exercises right-to-left text, so the tests run with the Hebrew interface.

## Layout

| Folder | What's there |
|---|---|
| `Sources/MeetsmithCore/Audio`, `Live` | Capture of microphone and system audio, on-device speech recognition, dictation |
| `Sources/MeetsmithCore/AI` | The AI options (`LLMEngine`), summaries, chat, briefs, documents |
| `Sources/MeetsmithCore/Meetings` | Calendar, meeting detection, automatic start and stop |
| `Sources/MeetsmithCore/Store` | SQLite storage, settings, migrations |
| `Sources/MeetsmithCore/Support` | Localization (`tr`) and the feature switchboard |
| `Sources/Meetsmith` | The SwiftUI app |

## Guidelines

- **Every user-facing string goes through `tr("English", "Hebrew")`.** If you don't write Hebrew, put the English in both and say so in the pull request; someone will translate it.
- Swift 6 strict concurrency. No new warnings.
- Audio never leaves the Mac. A change that would send audio, or anything else, somewhere new needs a discussion first.
- Add a test for a bug fix or a new behaviour in `Tests/MeetsmithCoreTests`.
- Keep pull requests focused. Describe what a user would see before and after.

## Adding an AI option

Implement `LLMEngine.stream(_:)`, add a case to `EngineChoice` in `Settings.swift` with its label, command or key name and default model, and wire it in `AppModel.engine(timeout:)`. `CommandEngines.swift` and `APIEngines.swift` show both kinds.

## Translations

The interface is English and Hebrew today. To add a language, open an issue and I'll work out the approach with you.

## License of contributions

Meetsmith is licensed under [FSL-1.1-MIT](LICENSE.md). By opening a pull request, you agree that your contribution is licensed under the same terms, and that the project's copyright holder may also license it under other terms in future versions of Meetsmith.

## Code of conduct

Be kind, assume good intent, and keep discussions about the work.
