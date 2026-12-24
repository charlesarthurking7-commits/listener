<p align="center">
  <img src="docs/images/icon.png" width="112" alt="Listener's icon: both sides of a call as bars, yours above the line in cyan and theirs below it">
</p>

<h1 align="center">Listener</h1>

<p align="center">
  <strong>Live answers on your calls, and dictation everywhere else.</strong><br>
  A native macOS app that hears both sides of a call and hands you the right thing to say, powered by Claude.
</p>

<p align="center">
  <a href="https://github.com/charlesarthurking7-commits/listener/actions/workflows/ci.yml"><img src="https://github.com/charlesarthurking7-commits/listener/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-111?logo=apple" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/Swift-6.2.3%2B-F05138?logo=swift&logoColor=white" alt="Swift 6.2.3 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-625EF0" alt="MIT licence"></a>
</p>

<p align="center">
  <img src="docs/images/main-window.png" width="900" alt="The main window: calls grouped by day, and a call's page with who spoke when, its length and cost, and what is yours to do">
</p>

Listener sits in your menu bar. Start a call and it transcribes you and everyone else
live, in a slim window that floats over Meet, Teams or Zoom without ever taking the
keyboard. Press a hotkey and Claude streams an answer to what was just asked. When the
call ends it writes the notes: what was said, what you agreed, what you have to do, and
a follow-up email. Between calls, press fn twice in any app and speak. Hand it a link to
a video, or a recording, and it transcribes that too.

## On a call

<img src="docs/images/floating-window.png" width="380" align="right" alt="The floating window during a call: the red recording light with the time, the six answers to ask for, and a deep answer with a note for you">

- **Both sides, live.** Your microphone is "You" and the Mac's audio is "Them", through
  a Core Audio tap: no virtual audio driver to install.
- **Answers on a hotkey.** A quick answer from Claude Sonnet 5.6 starts in about a
  second; a deep one from Claude Opus 5.6 takes on harder questions; a recap reads the
  whole call so far. When nothing has been asked of you, it answers or checks what is
  being discussed, and pressing again brings something new. Notes meant only for you
  are kept apart from the words to say.
- **Work on your screen.** For a task you have open, such as code to write or a
  spreadsheet someone is sharing, one hotkey reads a picture of your screen and gives
  a plan to talk through; the solution follows on its own, written in the background
  from that plan. Another answers whatever is asked about it, knowing both.
- **Grounded.** Answers may use general knowledge but never invent the call's facts:
  amounts, account or ticket numbers, dates or names. They say what to check instead.
- **Call types.** Work call or your own, each with its own instructions and
  background: drop in documents, paste a page or its link, or write a brief.
- **Out of the way.** The window never takes focus, sizes itself to what it shows, and
  can hide its contents from screen sharing.

<br clear="right">

| Shortcut | What it does |
| --- | --- |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>L</kbd> | Start or stop listening |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>A</kbd> | Quick answer |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⇧</kbd><kbd>A</kbd> | Deep answer |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>P</kbd> | Plan for the task on your screen; its solution follows. Again brings the plan back (with <kbd>⇧</kbd>, a new plan) |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>K</kbd> | Keep this page for the plan, when the task runs over several |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>D</kbd> | Answer about what is on your screen (with <kbd>⇧</kbd>, the solution again) |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> | Recap so far |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>[</kbd> and <kbd>]</kbd> | Back and forward through the call's answers |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>H</kbd> | Show or hide the floating window |

## After the call

Every call is kept on your Mac with its transcript, the answers you were given and a
summary: a title saying who it was with and what about, decisions, open questions, a
follow-up email to copy, and action items you tick off, with yours apart from the ones
you are waiting on. Search finds any word said on any call. Each call shows what it cost.

## Recordings

Paste a link to a video, or drop in an audio or video file, and Listener transcribes it
in the background while you get on with something else. The speech is recognised on the
Mac by Parakeet Ultra, the model dictation uses: an hour of talk takes about ten
seconds. It is saved under **Recordings**, apart from your calls, with a timed
transcript and Claude's notes on it: what it covers, its main points, and the claims and
numbers in it. A notification says when a transcript is ready.

Links are fetched with [yt-dlp](https://github.com/yt-dlp/yt-dlp), so YouTube and most
video sites work; files can be mp4, mov, m4a, mp3 or wav. `listener transcribe` does the
same from the terminal.

## Dictation, in any app

<img src="docs/images/insights.png" width="900" alt="The Insights page in dark mode: words dictated, time saved and the streak, then a bar for each day, speed against typing, the apps dictated into, and the last 30 days of calls">

Press fn twice, speak, and press fn again. The words are recognised on the Mac by
Parakeet Ultra on the Neural Engine, then tidied by Claude for the app you are typing
into: fillers and false starts gone, corrections applied, and lists pasted as real lists
in Outlook, Teams, Notes and Slack. Tidying starts at each pause, not at the stop, so
the text is usually there within a second of it. In Warp, cmux and Terminal it is written
up as a prompt for your AI agent: what you want first, with every limit and doubt kept,
and nothing added. Say "at Ed" to tag someone, and end with "press enter" to send the
message. Fix a name it got wrong and it learns the spelling for next time. **Insights**
shows how much you dictate, how fast, the time it saves over typing, the apps it goes
into and your streak.

## How it works

```mermaid
flowchart LR
    mic["Your microphone"] --> stt["Speech to text<br/>Apple on-device or Google"]
    tap["The Mac's audio<br/>Core Audio tap"] --> stt
    stt --> transcript["Turns and transcript"]
    transcript -->|"⌃⌥A · ⌃⌥S"| sonnet["Claude Sonnet 5.6"]
    transcript -->|"⌃⌥⇧A"| opus["Claude Opus 5.6"]
    sonnet --> card["Answer card"]
    opus --> card
    transcript -->|"Stop"| notes["Summary, action items<br/>and follow-up email"]
```

Each answer gets the recent conversation, the call type's instructions and background,
a line about you, and what it suggested in the last few minutes. The background is held
in Claude's prompt cache for the call, so even long documents add no noticeable time.
An answer from your screen adds the picture after all of that, so it reads the same
cache.
Every answer logs its timings from end of speech to first word, and the costs are
tracked per call.
[docs/PLAN.md](docs/PLAN.md) explains the architecture and the decisions behind it.

## Privacy

- **Nothing is recorded until you press Start**, and while Listener listens a pulsing
  red light and a filled menu bar icon say so. The window can hide its contents from
  screen sharing, and Settings can take Listener out of the Dock and the menu bar. The
  recording itself is never hidden from you: macOS shows its own orange microphone dot
  whenever Listener is listening.
- **Calls stay on your Mac**, under `~/Library/Application Support/Listener/sessions`,
  for 30 days. Audio is not kept unless you turn it on.
- **Speech is recognised on the Mac** by default (for calls, from macOS 26); Google
  Speech-to-Text in the EU is the alternative. What was said goes to Anthropic for
  answers and summaries, and the API key lives in the Keychain.
- **Your screen is pictured only when you ask**, once, for an answer asked with the
  screen. The picture leaves out Listener's own windows, goes to Anthropic with that one
  request and is not kept on the Mac.
- **Dictation keeps no audio and nothing you dictate**: only the spellings it learned,
  and daily counts: words, the apps they went into and what tidying cost.
- **A link's audio is deleted as soon as it is transcribed**, with any copy made of a
  recording's audio on the way, whether the import worked, failed or was cancelled. A
  file of yours is only read. The transcript and its summary are what is kept, for as
  long as calls are; the words go to Anthropic for the summary.

Laws on recording calls differ between countries and states, and many need everyone's
consent. Tell the people on the call when Listener is listening.

## Requirements

- Apple Silicon Mac, macOS 15 or later. Calls need macOS 26 to be transcribed on the Mac
  and use Google before that; English dictation and recordings only need macOS 15.
- Xcode 26.2 (Swift 6.2.3) or later, or its Command Line Tools (`xcode-select --install`).
- A microphone that works with the lid closed (the built-in mics are off in clamshell
  mode), and headphones on calls so the mic does not hear the other side.
- An [Anthropic API key](https://console.anthropic.com/) for answers, summaries and
  dictation's clean-up.
- For Google speech-to-text only: a GCP project with the Speech-to-Text API enabled and
  `gcloud auth application-default login`.
- For transcribing links only: [yt-dlp](https://github.com/yt-dlp/yt-dlp)
  (`brew install yt-dlp`).

## Quick start

```sh
git clone https://github.com/charlesarthurking7-commits/listener.git
cd listener
scripts/run.sh                                                    # build and open the app
build/Listener.app/Contents/MacOS/listener secrets set anthropic   # store your API key
```

Or paste the key into **Settings**, under API key. On macOS 26 and later that is all:
speech recognition runs on the Mac. On older systems, pick Google Cloud under
**Settings**, Speech. Fill in **About you and your calls** under Answers so answers fit
your role (see [`settings.example.json`](settings.example.json)), then press **Start
call** or <kbd>⌃</kbd><kbd>⌥</kbd><kbd>L</kbd>.

To try it without a call, `listener demo` plays a recorded call into the window, and
`listener replay` runs a fixture call through the whole pipeline in the terminal:

```sh
listener replay Fixtures/delayed-executions/me.wav Fixtures/delayed-executions/them.wav \
    --script Fixtures/delayed-executions/script.json --ask-at 0:30,0:39
```

[docs/USAGE.md](docs/USAGE.md) covers everything else: both windows, hotkeys, call types,
recordings, dictation, the terminal, replay, settings, API keys, where files go and
troubleshooting.

## macOS permissions

[First run](docs/USAGE.md#first-run), step 4, lists the permissions macOS asks for and
where to change them.

macOS ties permissions to the app's code signature. `scripts/build-app.sh` signs ad hoc,
which changes with every build, so macOS asks again after rebuilds. To keep permissions,
give it a stable identity once. The build script picks it up from then on.

- **Apple Development certificate** (best, free with any Apple ID): in Xcode, Settings >
  Accounts, add your Apple ID, select its team, Manage Certificates, then + and Apple
  Development. Its Team ID also makes the Keychain's "Always Allow" for the API key
  last across rebuilds.
- **Self-signed**: Keychain Access > Certificate Assistant > Create a Certificate, name
  `Listener Dev`, "Self Signed Root", "Code Signing". Permissions last, but a
  certificate without a Team ID can't keep "Always Allow": macOS remembers it for that
  build only, so the Keychain asks again after every rebuild.

Changing from one identity to the other makes macOS ask for each permission once more.
The scripts launch the app through `open` so that macOS asks on behalf of Listener; a
command run straight from Terminal gets its permissions through your terminal app.

## Development

```sh
swift build                  # everything (the macOS targets build only on macOS)
swift test                   # ListenerCore, GoogleSpeech and ClaudeAPI tests, also on Linux
scripts/build-app.sh         # release app bundle
scripts/package-app.sh       # pack it into build/Listener.dmg
scripts/verify-app.sh        # check that disk image as someone who downloaded it would meet it
swift format lint --strict --recursive Sources Tests Package.swift Tools/SpeechBench/Sources Tools/SpeechBench/Package.swift
swift format --in-place --recursive Sources Tests Package.swift Tools/SpeechBench/Sources Tools/SpeechBench/Package.swift
scripts/generate-protos.sh   # regenerate the Speech-to-Text gRPC client
python3 scripts/make-icon.py # redraw the app icon (needs Pillow: pip3 install pillow)
```

Build release binaries with `scripts/build-app.sh` rather than `swift build -c release`.
It compiles the dependencies for the same macOS version as Listener; without that the
optimised app crashes in `Task.sleep` (see the comment in the script).

```
Sources/ListenerCore   platform independent: audio framing, VAD, turn detection,
                       the call session, prompts, call types, web pages, cost, settings,
                       storage, dictation's clean-up and dictionary, importing
                       recordings, replay, fakes
Sources/GoogleSpeech   Speech-to-Text v2 streaming over gRPC, Google credentials
Sources/ClaudeAPI      Anthropic Messages API client with streaming
Sources/ListenerMac    capture (Core Audio tap, AVAudioEngine, ScreenCaptureKit), on-device
                       speech, reading PDF and Word files, fetching and transcribing
                       recordings, hotkeys, Keychain, dictation, the main window, the
                       floating window and the menu bar item
Sources/ListenerApp    the `listener` executable: the app and its subcommands
Tests/                 swift-testing suites, including end-to-end runs on the fixtures
Fixtures/              three invented broker calls (two channels plus script) for replay;
                       see Fixtures/README.md to regenerate them
Protos/                trimmed Speech-to-Text v2 proto the gRPC client is generated from
App/                   Info.plist, entitlements and the app icon, which
                       scripts/make-icon.py draws
```

[CI](.github/workflows/ci.yml) runs on every push. It lints the code, the workflows and the
scripts, looks for leaked secrets and packages with known vulnerabilities, and runs the
tests on Linux and macOS. On the Mac it also builds the app, packs it in a disk image and
checks that download: signature, entitlements, version, and a fixture call replayed through
it. Every run keeps its disk image for a week.

A version tag puts a build through the same checks, then signs, notarises and publishes it:
see [docs/RELEASING.md](docs/RELEASING.md). [CHANGELOG.md](CHANGELOG.md) says what changed.

## Credits

Dictation recognises speech with [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra)
by moondream, a post-training of NVIDIA's
[Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), both under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), run through
[FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0).

## Licence

[MIT](LICENSE) © 2026 Charlie King. The screenshots show invented calls.
