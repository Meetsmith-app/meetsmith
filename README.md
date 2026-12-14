<p align="center">
  <img src="assets/banner.png" alt="Meetsmith: free meeting notes for your Mac. Your AI, your data." width="100%">
</p>

<p align="center">
  <a href="https://github.com/Meetsmith-app/meetsmith/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/Meetsmith-app/meetsmith?color=F26A2E&labelColor=14171C&label=release"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-E9E4DA?labelColor=14171C"></a>
  <img alt="macOS 26 or later" src="https://img.shields.io/badge/macOS-26%2B-E9E4DA?labelColor=14171C&logo=apple&logoColor=E9E4DA">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F26A2E?labelColor=14171C&logo=swift&logoColor=F26A2E">
  <a href="https://github.com/Meetsmith-app/meetsmith/actions/workflows/ci.yml"><img alt="Tests" src="https://img.shields.io/github/actions/workflow/status/Meetsmith-app/meetsmith/ci.yml?label=tests&labelColor=14171C"></a>
</p>

<h3 align="center">Meeting notes that are yours: recorded on your Mac, transcribed on your Mac,<br>summarized by the AI you already use.</h3>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#why-meetsmith">Why</a> ·
  <a href="#features">Features</a> ·
  <a href="#bring-your-own-ai">Your AI</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#roadmap">Roadmap</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

---

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/Meetsmith-app/meetsmith/main/install.sh | bash
```

The script downloads the latest release, checks that your Mac runs macOS 26 or later, and puts **Meetsmith** in your Applications folder. It never asks for your password. Prefer to read it first? [It's short](install.sh).

<details>
<summary><b>Build from source instead</b></summary>

You need macOS 26 and Xcode 26 (or its command line tools).

```bash
git clone https://github.com/Meetsmith-app/meetsmith.git && cd meetsmith && scripts/build-app.sh && open build/Meetsmith.app
```

`MEETSMITH_UNIVERSAL=1 scripts/build-app.sh` builds for both Apple silicon and Intel.
</details>

## Why Meetsmith

Paid meeting recorders charge every month, send your audio to their servers and lock your notes inside their app. Meetsmith does the same job without any of that.

| | Meetsmith | Typical paid recorder |
|---|---|---|
| **Price** | Free and open source | Monthly subscription |
| **Where audio goes** | Nowhere. Transcribed on your Mac, then deleted | Uploaded to the vendor's cloud |
| **Which AI writes the notes** | Yours: Claude, Gemini or OpenAI, by subscription or API key | The vendor's choice |
| **Bot in your call** | None. It listens to your Mac, not to the call | Often a visible bot joins |
| **Your notes** | A local database plus PDF, Word and Markdown export | Inside the vendor's app |
| **Code** | Open, MIT licensed, read every line | Closed |

## Features

<p align="center">
  <!-- Screenshot: replace with docs/screenshots/home.png -->
  <img src="assets/social-preview.png" alt="Meetsmith" width="80%">
</p>

- **Records any meeting app.** Zoom, Meet, Teams, Slack huddles, FaceTime or a phone call through your Mac. Your microphone and the other attendees are captured as two separate channels, so the transcript knows who is you.
- **Transcribes on your Mac.** Apple's on-device speech recognition, in English, Hebrew and every language your Mac supports. No audio leaves the computer, and it's deleted once the text exists.
- **Knows who said what.** Names each speaker from the meeting app's active-speaker tile and matches them to the calendar invite, so the transcript shows real names, not "Speaker 2".
- **Notices meetings for you.** Reads your calendar and offers to record when a meeting starts, or when an app starts using the microphone. It can start and stop by itself if you want it to.
- **Notes in the shape you want.** Built-in templates for team meetings, customer calls, one-on-ones and interviews, plus your own. Summaries arrive while you watch, with decisions and action items If you hit your AI plan's limit, Meetsmith tries again by itself later.
- **Ask across all your meetings.** "What did we promise the client about the launch date?" gets an answer with links to the moments it came from.
- **Before and after.** A short brief before a meeting, from earlier meetings with the same people, and a follow-up mail draft after it.
- **Documents from a meeting.** Turn a discussion into a spec, a proposal or minutes, ready to export as PDF, Word or Markdown.
- **Dictation anywhere.** Hold a hotkey, speak, and the text appears where your cursor is, in any app.
- **Automations.** File meetings into folders, save Markdown to a folder of your choice, or send a webhook, by guest, company, title or series.
- **Slides it saw.** Optionally keeps a still picture of a shared screen when it changes, so the notes can point to the slide.
- **For your AI agents.** A read-only MCP server lets the agents on your Mac search your meetings, with nothing they can change.
- **English and Hebrew.** The whole app, including right-to-left layout, exports and Word documents.

<!-- GIF: docs/media/record-to-summary.gif, a meeting going from recording to finished notes -->

## Bring your own AI

Meetsmith writes no notes with an AI of its own. Pick one in **Settings → AI**; you can switch at any time.

| Option | What you need | How it connects |
|---|---|---|
| **Claude Code** (subscription) | A Claude plan and `npm install -g @anthropic-ai/claude-code` | Runs the `claude` command you're signed in to |
| **Gemini CLI** (subscription or free tier) | `npm install -g @google/gemini-cli` | Runs the `gemini` command you're signed in to |
| **Codex CLI** (subscription) | A ChatGPT plan and `npm install -g @openai/codex` | Runs the `codex` command in a read-only sandbox |
| **Anthropic API** | An API key | Stored in your macOS Keychain |
| **Gemini API** | An API key from Google AI Studio | Stored in your macOS Keychain |
| **OpenAI API** | An API key | Stored in your macOS Keychain |

The model name is editable, so you can use any model your account offers.

**Calendar and mail.** Meetsmith reads every calendar you've added to the macOS Calendar app (iCloud, Google, Exchange and others). If you use Claude, it can also read your Google Calendar and find related mail threads through the connectors of your own Claude account, read-only.

## Privacy

- Audio is processed on your Mac and deleted after transcription. Meetsmith keeps text, not recordings.
- Your notes live in a local database in your user folder. Nothing syncs anywhere unless you set up an export or a webhook yourself.
- The only text that leaves your Mac is what you send to the AI you chose, under your own account and its terms.
- No accounts, no analytics, no tracking.
- Transcripts delete themselves after 30 days by default and the notes stay. You can change the period, or erase everything, in Settings.

**Recording consent.** Laws on recording conversations differ between countries and states, and many require that everyone agrees. When recording starts, Meetsmith offers a short consent message you can paste into the meeting chat. You are responsible for telling attendees and for following the law where you and they are.

More in [PRIVACY.md](PRIVACY.md).

## Roadmap

- **Windows and Linux.** Planned as a cross-platform app that reuses the same note format, with native audio capture on each system.
- Speaker names for in-room meetings with several people on one microphone.
- More languages for the interface.

Ideas and votes are welcome in [Discussions](https://github.com/Meetsmith-app/meetsmith/discussions) and [Issues](https://github.com/Meetsmith-app/meetsmith/issues).

## Contributing

Bug reports, translations and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Use it, change it, ship it.

<p align="center"><br><img src="assets/logo/logo-mark-512.png" width="56" alt=""><br><sub>Forged for people who'd rather be in the meeting than taking notes.</sub></p>
