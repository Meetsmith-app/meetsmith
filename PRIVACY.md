# Privacy

Meetsmith is built so that your meetings stay yours.

## What stays on your Mac

- **Audio.** Captured from your microphone and from the meeting app, transcribed by Apple's on-device speech recognition, and deleted once the text exists. Meetsmith keeps no recordings.
- **Transcripts, notes, chats and settings.** Kept in a local SQLite database in `~/Library/Application Support/Meetsmith`. Transcripts are deleted after 30 days by default; summaries stay until you delete them. You can change this in Settings.
- **API keys.** Kept in your macOS Keychain.
- **Slide pictures**, if you turn them on. Kept next to the note and deleted with it.

## What leaves your Mac, and only when you ask

- **Text you send to your AI.** When Meetsmith writes a summary, answers a question or drafts a document, it sends the relevant transcript text to the AI option you chose: the `claude`, `gemini` or `codex` command you're signed in to, or the API you gave a key for. That provider's terms and privacy policy apply to it.
- **Calendar and mail reads through Claude.** If you turn them on, Meetsmith asks your own Claude account's connectors to read calendar events or mail threads. It can only read; it has no way to change anything.
- **Exports and automations you set up.** Markdown files, Word documents and webhooks go where you point them.

## What Meetsmith never does

- No accounts, sign-ups or servers of its own.
- No analytics, telemetry or tracking.
- No bot joins your call.

## Recording consent

Many places require the agreement of everyone in a conversation before it's recorded or transcribed. When recording starts, Meetsmith offers a short message you can paste into the meeting chat. You are responsible for informing attendees and following the law that applies to you and to them.

## Deleting everything

Settings → Delete everything removes every meeting, note, transcript, setting and stored key.
