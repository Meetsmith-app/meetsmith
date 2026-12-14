<p align="center">
  <img src="assets/banner.png" alt="Meetsmith: your meetings, your Mac, your AI." width="100%">
</p>

<p align="center">
  <a href="https://github.com/Meetsmith-app/meetsmith/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/Meetsmith-app/meetsmith?color=F26A2E&labelColor=14171C&label=release"></a>
  <img alt="macOS 26 or later" src="https://img.shields.io/badge/macOS-26%2B-E9E4DA?labelColor=14171C&logo=apple&logoColor=E9E4DA">
  <img alt="Windows coming soon" src="https://img.shields.io/badge/Windows-soon-F26A2E?labelColor=14171C">
  <img alt="Linux coming soon" src="https://img.shields.io/badge/Linux-soon-F26A2E?labelColor=14171C">
  <a href="LICENSE.md"><img alt="License FSL-1.1-MIT" src="https://img.shields.io/badge/license-FSL--1.1--MIT-E9E4DA?labelColor=14171C"></a>
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-E9E4DA?labelColor=14171C&logo=swift&logoColor=F26A2E">
  <a href="https://github.com/Meetsmith-app/meetsmith/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/Meetsmith-app/meetsmith?color=F26A2E&labelColor=14171C&logo=github"></a>
</p>

<h3 align="center">Meeting notes that write themselves.<br>Recorded on your Mac. Written by the AI you already use. No bot in your call.</h3>

<p align="center">
  <img src="docs/media/meetsmith-promo.gif" alt="Meetsmith in 25 seconds: it notices the meeting, records it, your AI writes the notes, and you can ask questions across meetings" width="100%">
  <br><sub><a href="docs/media/meetsmith-promo.mp4">Watch it in HD</a></sub>
</p>

<p align="center">
  <a href="#-install-in-one-line"><b>Install</b></a> ·
  <a href="#-what-it-does">Features</a> ·
  <a href="#-bring-your-own-ai">Your AI</a> ·
  <a href="#-privacy">Privacy</a> ·
  <a href="#-whats-next">Roadmap</a>
</p>

> [!TIP]
> **Windows and Linux versions are on the way.** Hit **⭐ Star** and **Watch → Custom → Releases** on this repo and GitHub will tell you the moment they land.

## ⚡ Install in one line

```bash
curl -fsSL https://raw.githubusercontent.com/Meetsmith-app/meetsmith/main/install.sh | bash
```

That's it. The script grabs the latest release, checks you're on macOS 26 or later, and drops **Meetsmith** into Applications. No password prompt, no account, no sign-up. Want to read it first? [It's short](install.sh).

<details>
<summary><b>Rather build it yourself?</b></summary>

You need macOS 26 and Xcode 26 (or its command line tools).

```bash
git clone https://github.com/Meetsmith-app/meetsmith.git && cd meetsmith && scripts/build-app.sh && open build/Meetsmith.app
```

`MEETSMITH_UNIVERSAL=1 scripts/build-app.sh` builds for both Apple silicon and Intel.
</details>

## 👋 Why I built this

Most meeting note-takers charge you every month, send a bot into your calls and keep your notes on their servers. I wanted one that does none of that, so I built it for my own Mac first.

Meetsmith is that app, cleaned up so anyone can use it. It records on your Mac, transcribes on your Mac, and lets the AI you already pay for write the notes. I never see your meetings, because there's no server of mine in the loop.

| | **Meetsmith** | Typical paid recorder |
|---|---|---|
| 💸 **Price** | Free | Monthly subscription |
| 🎙️ **Your audio** | Transcribed on your Mac, then deleted | Uploaded to someone's cloud |
| 🤖 **Who writes the notes** | Your AI: Claude, Gemini or OpenAI | Whatever they picked |
| 👻 **Bot in your call** | Never. It listens to your Mac | Often joins as a guest |
| 📂 **Your notes** | Local, plus PDF, Word and Markdown | Locked in their app |
| 🔍 **Code** | Source available, read every line | Closed |

## ✨ What it does

<!-- SCREENSHOTS: real app screenshots go here (docs/screenshots/en). -->

**🎙️ Records any meeting.** Zoom, Meet, Teams, Slack huddles, FaceTime, even a phone call through your Mac. Your mic and the other side are captured separately, so it always knows which words are yours.

**🧠 Transcribes on device.** Apple's on-device speech recognition, in English, Hebrew and every language your Mac speaks. Audio never leaves the machine, and it's deleted once the text exists.

**🏷️ Knows who said what.** Picks up names from the meeting app's speaker tile and the calendar invite. Real names, not "Speaker 2".

**🔔 Shows up on time.** Sees the meeting on your calendar, or an app grabbing the mic, and offers to record. Or let it start and stop by itself.

**📝 Notes the way you like them.** Templates for team syncs, customer calls, one-on-ones and interviews, or write your own. Decisions and action items stream in as you watch. Hit your AI plan's limit? It quietly tries again later.

**💬 Ask your meetings anything.** "What did we promise the client about the launch date?" You get the answer with links to the exact moments.

**📨 Before and after.** A quick brief before the call from past meetings with the same people, and a follow-up mail draft when it ends.

**📄 Meeting to document.** Turn a discussion into a spec, a proposal or minutes. Export as PDF, Word or Markdown.

**⌨️ Dictation anywhere.** Hold a hotkey, talk, and the text lands wherever your cursor is.

**⚙️ Automations.** Auto-file by guest, company, title or series. Save Markdown to any folder or fire a webhook.

**🔌 Plays nice with agents.** A read-only MCP server lets the AI agents on your Mac search your meetings without touching anything.

**🌍 English and עברית.** The whole app, right-to-left layout and exports included.

## 🤖 Bring your own AI

There's no AI of mine inside. Pick yours in **Settings → AI** and switch whenever you like.

| Option | What you need | How it connects |
|---|---|---|
| **Claude Code** | A Claude plan + `npm i -g @anthropic-ai/claude-code` | Runs the `claude` command you're signed in to |
| **Gemini CLI** | `npm i -g @google/gemini-cli` (free tier works) | Runs the `gemini` command you're signed in to |
| **Codex CLI** | A ChatGPT plan + `npm i -g @openai/codex` | Runs `codex` in a read-only sandbox |
| **Anthropic API** | An API key | Kept in your macOS Keychain |
| **Gemini API** | A key from Google AI Studio | Kept in your macOS Keychain |
| **OpenAI API** | An API key | Kept in your macOS Keychain |

Any model your account offers works, because the model name is editable.

**Calendar and mail.** It reads every calendar in the macOS Calendar app (iCloud, Google, Exchange and more). With Claude, it can also look up your Google Calendar and related mail threads through your own Claude connectors, read-only.

## 🔒 Privacy

- 🎧 Audio is processed on your Mac and deleted after transcription. Text stays, recordings don't.
- 💾 Notes live in a local database in your user folder. Nothing syncs unless you set up an export or webhook.
- 📤 The only text that leaves your Mac goes to the AI you chose, under your own account.
- 🚫 No accounts. No analytics. No tracking.
- 🧹 Transcripts clear themselves after 30 days by default, and your notes stay. Change it, or wipe everything, in Settings.

**Recording consent.** Recording laws differ by country and state, and many require everyone's agreement. When recording starts, Meetsmith offers a short consent message you can paste into the meeting chat. Telling people and following the law where you are is on you.

More in [PRIVACY.md](PRIVACY.md).

## 🗺️ What's next

- [x] **macOS**: here now
- [ ] **Windows**: in the works
- [ ] **Linux**: in the works
- [ ] Speaker names for in-room meetings on one microphone
- [ ] More interface languages

**⭐ Star the repo and Watch → Releases** to follow along. Ideas and votes are very welcome in [Issues](https://github.com/Meetsmith-app/meetsmith/issues).

## 🤝 Contributing

Bug reports, translations and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md).

## 📜 License

Meetsmith is **free to use and source-available** under the [Functional Source License 1.1 (FSL-1.1-MIT)](LICENSE.md).

- ✅ Use it for yourself, at work, for teaching or research, all free.
- ✅ Read the code, change it, and share your changes under the same terms.
- 🚫 Don't repackage it as a competing commercial product.
- 🔓 Every release turns into plain MIT two years after it comes out.

The Meetsmith name and logo belong to me and aren't covered by the license, so a fork needs its own name.

<p align="center"><br><img src="assets/logo/logo-mark-512.png" width="64" alt=""><br><b>Built by one person, for people who'd rather be in the meeting than typing it.</b><br><sub>If Meetsmith saves you a meeting's worth of notes, a ⭐ helps more than you'd think.</sub></p>
