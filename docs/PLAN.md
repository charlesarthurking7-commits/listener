# Listener: plan and architecture

The decisions behind Listener and how it is put together.

## 1. Language: Swift

Recommendation: a single native Swift app. Not Rust, not Python plus a Swift helper.

"Fastest" is decided by the network, not the language. Per answer the time goes to the
speech-to-text final (hundreds of ms) and the LLM's first token (hundreds of ms).
Processing a 100 ms audio chunk takes microseconds in any compiled language. Swift and
Rust are equally fast here. What separates them is how directly they reach the macOS
APIs this app is made of:

| Need | Swift | Rust | Python |
| --- | --- | --- | --- |
| System audio (Core Audio tap, ScreenCaptureKit) | first-party API | community bindings (objc2, screencapturekit crate) | PyObjC, or the Swift helper the spec already allows |
| Mic with echo cancellation (AVAudioEngine voice processing) | first-party | raw FFI | PyObjC |
| Floating, non-activating, always-on-top panel that never steals focus from Meet or Teams | `NSPanel`, a few lines | winit plus objc2 patches | Qt window flags that approximate it |
| Global hotkeys, Keychain, permission prompts tied to an `.app` bundle | first-party | crates, mostly fine | PyObjC, permissions land on Terminal |
| Streaming gRPC to Google Speech | grpc-swift 2 (official gRPC project) plus generated code | tonic, excellent | official SDK |
| Anthropic API | small client over URLSession (no official Swift SDK) | same (no official Rust SDK) | official SDK |
| Processes and languages in the finished app | 1 and 1 | 1 and 1 | 2 and 2 (Python core, Swift audio helper, socket between) |

Swift wins every row that is specific to this app and only loses on gRPC tooling, which
is a one-off code generation step. Rust's real advantage, cross-platform code, buys
nothing for a Mac-only tool. Python means two processes, a socket protocol, a Python
runtime to ship, and macOS permissions granted to Terminal instead of the app.

Structure that keeps this honest: all logic that is not macOS glue (turn detection,
prompt building, token budget, cost, storage, WAV handling, provider clients) lives in
`ListenerCore`, which is plain Foundation and builds and tests on Linux too. The UI and
capture code stay thin.

## 2. Challenges to the technical defaults

### 2.1 Python, PySide6 -> Swift, AppKit/SwiftUI
Section 1.

### 2.2 System audio: Core Audio process tap instead of ScreenCaptureKit
Recommendation: a Core Audio process tap (macOS 14.2+) on all system audio except our own
process, with ScreenCaptureKit kept as a fallback (`capture.systemAudioBackend = "sck"`).

| | Core Audio tap | ScreenCaptureKit |
| --- | --- | --- |
| Permission | "System Audio Recording Only" | full Screen Recording (the app could see your screen) |
| Recurring prompt | none found | "...is requesting to bypass the system private window picker..." every 30 days, still on macOS 26 and 27 |
| What runs | audio only | a video stream must run alongside the audio |
| Apple's advice | DTS recommends taps for audio-only capture | |
| Missing permission | silent buffers, no error | silent buffers, no error |

Known tap pitfalls, all handled in the capture layer:
- No API reports whether permission was granted; the app detects a channel that is pure
  digital silence and tells you which permission to check.
- Reports of taps going silent mid-session on macOS 26.x: a watchdog rebuilds the tap
  after sustained digital silence.
- The aggregate device has to be rebuilt when the output device changes (headset plugged
  in, Bluetooth connects).
- If the output device also has inputs (a headset), their buffers arrive in front of the
  tap's. Reading them as tap audio would put your voice on the "Them" channel, so only
  the tap's trailing buffers are read.
- With AirPods in call mode the tap and its stream report 48 kHz but the frames arrive
  at 24 kHz, the rate of the aggregate device's clock. Read at 48 kHz, "Them" played at
  double speed and an octave up, and the first two real calls came out as nonsense
  ("to, to, to", 95 s turns of a dozen words). The tap now reads at the aggregate's
  nominal rate, and for as long as it runs counts the frames that arrive against the
  host clock, switching to another standard rate when two one-second spans in a row
  agree on it (`DeliveredRateMonitor`). That also covers pressing Start before joining,
  when the AirPods only switch to call mode mid-recording. Every build logs the formats
  Core Audio reports.

### 2.3 Global hotkeys do not need Accessibility
The spec asks to document the Accessibility permission. Carbon's `RegisterEventHotKey`,
which every mainstream Mac hotkey library uses (including sindresorhus/KeyboardShortcuts),
needs no Accessibility or Input Monitoring permission. Only event taps and global
`NSEvent` monitors do. We use `RegisterEventHotKey`, so calls need nothing granted.

Dictation is the exception. fn on its own is not a hotkey `RegisterEventHotKey` can
take, and pasting into another app means posting Command-V, so dictation watches fn
through a listen-only event tap and asks for Accessibility, which covers both. It looks
only at fn, Escape, and whether another key went down.

### 2.4 The 1.5 s target includes your reaction time
"First tokens within 1.5 s of the speaker finishing" starts the clock before you press
the hotkey. We cannot control how fast you press it, so every answer logs both:

- **end of speech -> first token** (the spec's number), and
- **hotkey -> first token** (what the app controls, target under 1.0 s).

Two design choices protect the budget:

- On hotkey we send the transcript *including the current interim result*, so we never
  wait for the speech-to-text final to arrive.
- The HTTP/2 connection to the Anthropic API is opened at Start, where the key and every
  model ID are checked, and kept open with a small request every 45 s, so no answer
  pays for a new connection after a quiet stretch.
- An answer whose request has had no response after 2.5 s is sent a second time
  alongside the first, and whichever responds first is used. Responses normally start
  within a second: of 84 answers on real calls, the only two slower than 2.1 s waited
  8 s each, 20 seconds apart on 9 November 2026. A second request the API turns away is
  ignored, and the first is waited for. Tidying a dictation does the same; a summary
  doesn't, since nobody is watching for it, nor does an answer with pictures: megabytes
  take that long to send, and a second copy would only share the line with the first.
  The single retry after 10 s of silence stays, counted from when the request would have
  been sent at 2 Mbit/s, so a plan with kept pages is not given up on while it is still
  going out.
- With documents, the quick and deep system prompts are written to the prompt cache at
  Start and before they expire. A warm-up carries the tier's own thinking and effort,
  since both are part of the cached prompt. Sonnet 5.6 and Opus always think, and with
  thinking on `max_tokens` is cached too, so a warm-up is the real request, stopped at
  `message_start`. On a model that can turn thinking off it is sent with `max_tokens` 0.
  Checked on the live API on 3 November 2026: the first answer of each tier read the
  whole warm-up from the cache.

Optional, off by default: **draft ahead** (`answers.draftAhead`). When "Them" finishes a
turn, start generating a suggestion in the background and show it instantly if you press
the hotkey. On Sonnet a draft costs about $0.007, so 100 turns per call is about
70 cents.

### 2.5 Quick on Sonnet, Deep on Opus, both at low effort
Quick answers started on Haiku 5.5. Thirteen moments from real calls, replayed twice
each and scored by hand, showed most presses come when nothing has been asked of the
user, who wants to know what to add or whether what was just said is right. Haiku gave
1 good answer in 26 with the old prompt and 11 with the reworked one; Sonnet 5.5 gave
22 with the reworked one, and none bad. Haiku missed questions aimed at the user,
volunteered them for work and made up times. Sonnet's first word comes about 0.3 s
later (0.8 to 0.9 s against 0.55 s), which is worth it. Quick runs with thinking off
and effort `low`.

Sonnet 5.6 cannot turn thinking off, so for it "off" ends the system prompt with a
request not to think (`ModelProfile.noThinkingRequest`). On 23 December 2026, 14 moments
of the fixture calls, twice each, gave:

| Quick | First word, median | Slowest | Done, median | Within 1.5 s of the end of speech |
|---|---|---|---|---|
| Sonnet 5.5, thinking off | 0.46 s | 3.5 s | 1.6 s | 27 of 28 |
| Sonnet 5.6, effort `low` | 1.04 s | 2.4 s | 1.8 s | 16 of 28 |
| Sonnet 5.6, asked not to think | 0.55 s | 1.4 s | 1.5 s | 27 of 28 |

Only Quick asks. A recap was hardly quicker for it and listed a question already answered
as still open, and dictation was no quicker (0.78 s against 0.76 s).

Deep runs on Opus 5.6 at effort `low`. Opus always thinks, so for it "off" leaves the
thinking field out and the effort sets how much. On platform questions Opus got right
details that Sonnet stated wrongly and confidently, such as MT4's IP access list and
per-manager IP filters. On nine moments of the fixture calls its first word came in 1.9 s
at the median, against 2.8 s for Opus 5.5, and its answers are about 140 words. Every
answer logs its time to first token, so the choices can be checked against measurements.

### 2.6 Prompt caching: what it actually buys here
The system prompt is about 1.7k tokens with a line about the user, and it has a cache
breakpoint of its own. The transcript's breakpoints cover it too, but only once a
transcript block is complete: for the first few minutes of a call the transcript is one
growing block, and on a call on 3 November 2026 the first five answers each wrote the
whole prompt again and read none of it. The transcript is where caching pays later on,
so the rolling window is built to keep its prefix stable:

- The window start moves in steps (for example, drop the oldest 25% when the budget is
  exceeded) rather than sliding line by line. Between steps every request shares the
  previous request's prefix, so it is read from cache at 10% of the input price, which
  also shortens time to first token.
- A cache breakpoint sits at the end of the transcript in each request.

Budget: default 8k transcript tokens (about 20 minutes of non-stop conversation, more
with real pauses), hard cap 60k, so even a recap of a long call reads at most about
12 cents of transcript on Sonnet. Each hotkey request is a fresh single-turn request, not a growing
conversation, which keeps requests small and avoids any thinking-block bookkeeping.

### 2.7 Speech-to-text: Google is the weak link for latency
Google Cloud Speech-to-Text v2 stays the default as specified (EU multi-region endpoint
`eu-speech.googleapis.com`, location `eu`), behind the provider interface. But the
research says it is the stage most likely to break the 1.5 s budget. Because the hotkey
sends whatever text exists at that moment, slow STT doesn't so much delay the answer as
make it miss the last words of the question, which is worse.

- **Models in `eu` for en-GB**: `chirp_3`, `long`, `short`, `telephony`,
  `telephony_short`. Chirp 3 is the current model and supports streaming; its only
  latency control is `endpointing_sensitivity` (`SHORT`, `SUPERSHORT`).
- **No forced finalize.** Google cannot be told "the speaker stopped, give me the final
  now". Deepgram has a `Finalize` message for exactly this.
- **Published measurements** (third party, US region): Chirp 3 median final about 475 ms
  after the stream closes, and a median time to first text of about 4.5 s with interim
  results on, which suggests Chirp 3 interims are late or sparse. Deepgram Nova-3 in the
  same benchmarks: about 100 to 250 ms. Google was slightly more accurate (WER 2.8% vs
  3.8%). Nobody has published `eu` numbers.
- **Streams last at most 5 minutes**, so each channel rotates to a new stream at a pause
  around the 4 minute mark and re-sends audio after the last final. Audio goes in 100 ms
  frames (3,200 bytes, well under the per-request limit).
- **Voice activity timeouts close the stream**, they are not endpointing, so we don't
  use them; our own VAD marks end of speech.
- **Cost**: $0.016 per minute per channel, billed per second. Two channels for an hour is
  about $1.92. Skipping silence on the "Me" channel with the local VAD (keeping a short
  pre-roll so word onsets aren't clipped) roughly halves that channel's cost.
- **Swift client**: Google's new Swift SDK for Speech v2 is REST only, with no
  `streamingRecognize`. We generate a gRPC client from a trimmed copy of Google's proto
  with grpc-swift-2 (needs macOS 15). Auth is our own: Application Default Credentials
  from `gcloud auth application-default login` are refreshed in-process, and any other
  credential type falls back to `gcloud auth application-default print-access-token`.
  The `x-goog-user-project` quota header is sent for user credentials.

Decision after the cost discussion: on-device recognition (section 2.11) is the default,
being free and the lowest latency; Google stays as the specified cloud option. Cheaper cloud alternatives exist if on-device accuracy falls short on real calls:
AssemblyAI Universal-Streaming (about $0.15 per hour per stream) and Soniox (about $0.12,
vendor figure), both far below Google's $0.96 per hour per channel. Deepgram Nova-3 is
the fastest in published tests at roughly $0.29 to $0.46 per hour per channel. Any of
them needs an account, so none is built in. The comparison should run on recordings of
real calls (`storage.saveAudio`), not only on the fixtures, which are clean synthetic
speech and flatter every engine.

### 2.8 "Hide from screen sharing": measured, and built
Apple's documentation calls `NSWindow.SharingType.none` "a legacy constant that macOS no
longer uses" and says not to use it to keep content out of captures. Apple staff say there
is no public API for that (developer forum thread 792152), and reports from macOS 15 and
26 releases disagree on whether ScreenCaptureKit honours it. So it is measured, not
assumed. On macOS 26.3.1 with Chrome 157, a window marked `.none` is left out of:
- ScreenCaptureKit display screenshots and streams, with each kind of display filter and
  after the filter changes mid-stream;
- Chrome's whole-screen share, which is what Google Meet uses, including while a
  picture-in-picture window opens and closes;
- the `screencapture` tool's pictures and recordings, `CGWindowListCreateImage` and
  `CGDisplayCreateImage`.

The same window marked `.readOnly` shows in every one. It is not left out of the older
`CGDisplayStream`: an app that still captures that way shows the window. The Zoom and
Teams apps contain both the old and the new code and were not measured.

So Listener hides its floating window, not the main one, while Window > Hide During Screen
Sharing is on (off by default). It cannot hide a display mirrored to a TV or projector.
Because Apple does not promise this behaviour, check it again after macOS and browser
updates: share the whole screen in Meet and look at its preview.

### 2.9 The hardware setup matters more than any code
- **Clamshell mode**: the built-in mics are off with the lid closed. You need an external
  mic.
- **Headphones vs speakers**: on speakers the mic hears the other side, so "Me" would
  contain their words too. Options, in order of preference: headphones; Apple's voice
  processing (echo cancellation, `capture.voiceProcessing`); dropping "Me" segments
  that duplicate a recent "Them" segment.
- **Bluetooth headsets**: using a Bluetooth headset's mic switches its output to a low
  quality call profile and changes the output device's sample rate mid-call. The capture
  layer rebuilds the tap when the default output device or its format changes.

### 2.10 macOS 15 as the minimum
Core Audio taps need 14.2, grpc-swift 2 needs 15. macOS 26 and 27 are supported; Apple's
on-device speech needs 26, so on 15 calls use Google. Parakeet runs on 15 too.

### 2.11 On-device speech recognition as an option
macOS 26 added `SpeechAnalyzer`/`SpeechTranscriber`: on-device, long-form, streaming
recognition with interim ("volatile") results. Against Google it costs nothing, has no
network round trip, and keeps call audio on the Mac, which matters for client calls at
a regulated firm. Accuracy on British English and trading jargon is unknown until
measured. It is the default: `speech.provider = "auto"` picks it on Macs that support it
and Google elsewhere; `"apple"` or `"google"` pins one. The comparison that matters is on
recordings of real calls (`storage.saveAudio`).

### 2.12 Screen answers: a plan, its solution, and questions
Some questions are about what is on the screen, not what was said: a live coding
round, or a spreadsheet someone is sharing. Section 2.2 avoided Screen Recording for
audio; here it is the point, so it is optional and only ever used on a key press.

Measured on 10 November 2026 on mock tasks (a pandas task and a hard kata, in a browser
on a 2560x1440 display), with the real prompt and an interview call type:

- From the call alone, the quick model hedged on "what's going on with the row count at
  the bottom?", gave a wrong cause for a NaN, and wrote code with a column name that
  did not exist. With the picture it got all of them right, with the names and numbers
  from the screen.
- **Their own hotkeys, not every answer.** A plain answer's request is byte for byte what
  it was before, so nothing about ordinary calls changes, and the screen is only
  pictured when the user asks.
- **Three kinds, each with a key.** A first version had one key and let the model decide
  whether a plan, code or an answer was wanted. On a work call it followed the
  conversation and ignored the screen; told to keep to its solution, it wrote the whole
  solution out again on every follow-up. A plan, the solution and a question are now
  asked for by name, with rules of their own.
- **The solution follows its plan.** Asked for separately, the two could disagree, and
  what the user says would not match what they type. So a finished plan starts its
  solution, from the same picture and with the plan in the request. On the pandas task
  the plan took about 10 s and the solution about 20 s more, step for step with the
  plan.
- **The solution is written in the background.** On a hard kata it took over a minute,
  and a new request used to cancel the answer in flight. It now keeps going whatever
  else is asked, and never takes the card from the plan being read. A plan carries on in
  the same way when another answer takes the card (23 December 2026): with 7 to 9 s before
  its first word, a quick answer asked for meanwhile used to end it, and its solution.
- **The plan and solution stay for the whole call.** Other answers are shown back to the
  model for five minutes; a question about the solution can come half an hour later.
- **Pages kept for the plan.** A task is often longer than one screen, with its data in
  another tab. Measured on 12 November 2026 on a mock task whose README ran over two
  screens with the data on a third: planned from the data page alone, the plan guessed
  the task and asked what output was wanted; with the two README pages kept first
  (Control-Option-K on each), the plan and solution followed the README's rules in four
  runs of four, and checked a row of the data against a rule from a kept page. Each
  picture is named in the request ("Kept page 1:", "My screen now:"). On pictures the
  size of a real screen (1.1 MB), two kept pages moved the start of the response from
  1.5 s to 4.4 s after the press.
- **A solution written again is sent the plan's own screen too**, as one more kept page.
  The task is often no longer on the screen by then, and without it the solution had only
  the plan's words to go by.
- **A question goes without the kept pages**, so it stays quick, and learns what they
  said from the plan and solution. On its own that made it call the README's rules "my
  assumption" in four follow-ups of four; told that the plan and solution were written
  from pages no longer on the screen, none of six did. What neither of them mentions,
  it cannot know.
- **The plan opens with the task in plain words**: what is given, what is wanted back
  and the rules that decide the result, in four sentences at most, to say back before
  the steps. Asked for as "three or four sentences, about 70 words", it came as eight
  short sentences, one per rule; "four sentences at most, with the rules folded into one
  or two of them" gave four.
- **A press on unchanged code can run ahead.** Measured on 13 November 2026 with the pad
  part-way through a task: silent presses on the same screen went on to the code after
  the step last given, in both runs, and one reply in a real call said a step "is in"
  that the file never held. A rule that the next step is counted from the screen held
  in one run and not in the next, and the same build called code with a planted bug
  "right so far", which the rules without it caught. It was taken out again.
- **More effort for the plan and solution** (`answers.deepScreen`, Opus at medium). On
  the hard kata, one of three of Opus 5.5's solutions at effort low ran correctly on
  every input and all three at medium, with the first word after 34 to 62 s against 19
  to 22 s. On an easier task at medium, both of Opus 5.6's solutions ran correctly, with
  the first word after 7 and 9 s against 12 and 17 s for Opus 5.5.
- **After the cached prompt.** The picture and its rules go in the last, uncached part of
  the request, so a screen answer reads the same cached system prompt and transcript
  as any other of its tier. On Sonnet 5.5 a question's first word came at about 1 s on a
  mock screen and 1.5 to 3 s on a real, busier one, where the picture is about 1.2 MB.
  Sonnet 5.6 thinks first when the task is hard, though asked not to: eight questions
  about a coding task took 3.7 s against 1.65 s. All three answers with code ran
  correctly, against four of five.
- **The whole display**, scaled to the most the API reads: 2576 px on the long side and
  4,784 patches of 28 px, which is 2383 x 1540 on a MacBook Pro's display. A larger
  picture is scaled down again on arrival. It read as well as the task's window alone,
  and needs no choosing.
- **Large displays stay legible, so there is no cropping, tiling or text recognition.**
  Checked on 23 December 2026 with random code at 12 px and figures at 13 px, drawn in
  Chromium, scaled as the app does and read back by Opus 5.6. Every one of the 23 to 52
  code words and 84 figures was right on a 5K or 6K display, on a 4K one without scaling,
  and on one 5120 px wide (0.5 px sent for each point). One figure in 84 was misread at
  3440 px. The 4K one was read whole, the others from a part of the picture at the size
  sent. Not checked: Sonnet, which answers questions, and macOS's own text rendering.
- **The display with the front window**, not the largest: a call can fill one display while
  the task is in a smaller window of the same browser on another.
- **No plan without the picture.** A question or a solution whose picture cannot be taken
  goes from the transcript and says so. A plan fails instead, with the reason: written
  blind it was a guess that stayed the call's plan, with a solution built on it and the
  Plan key only showing it again. A picture takes about 0.04 s, and 0.15 s for the first
  of a run (6 December 2026), so nothing is warmed at Start. A question gives up on one
  after 1.5 s, a plan or a solution after 5 s.
- **JPEG at quality 0.95.** At 0.85 the model misread the syntax-coloured code in four
  answers of six; at 0.95 in none of six, the same as PNG, which is several times larger
  once a screen has photos or video on it.
- **Tasks that are not code, and tasks cut off.** The solution's rules spoke only of code,
  and nothing asked the plan to say that part of the task was out of view. Both now have a
  rule. Neither has been measured yet: `Fixtures/README.md` says how.
- No draft ahead for these, since a draft would mean picturing the screen unasked. The
  picture is not saved with the call.

### 2.13 Recordings: a link or a file, transcribed on the Mac
A video or a recording is not a call: nobody is "Me", nothing is asked live, and it
should not sit among the calls. So it has a section and a folder of its own, but is
saved as a session exactly as a call is, which gives it the calls' list, search, page
and retention for nothing. Measured on 24 November 2026 on an M3 Pro, with an hour-long
talk from YouTube (59:47):

- **Parakeet on the whole file.** FluidAudio reads the file from disk a stretch at a
  time and returns each word piece with its time. The hour took 5 s to download, 2 s to
  get ready and 8 s to transcribe, then 18 s for Claude's notes; loading the model cold
  adds about 10 s the first time.
- **One loaded model.** The model is about 600 MB in memory, so imports use the one
  dictation has loaded. They get a recognizer of their own on it (`AsrManager` is an
  actor, and a long file would otherwise keep a dictation waiting behind it).
- **yt-dlp for links**, run directly with a list of arguments, never through a shell,
  and only for http and https links. It is asked for audio alone, m4a first, which
  AVFoundation reads without ffmpeg. An app opened from Finder has no Homebrew on its
  PATH, so `/opt/homebrew/bin` and `/usr/local/bin` are searched, and passed on, because
  yt-dlp looks there for the JavaScript runtime YouTube needs.
- **Stereo is mixed down first.** FluidAudio converts with a plain `AVAudioConverter`,
  which keeps a stereo file's left channel: a tone on the right channel alone came out
  as silence. Whoever is on the right of an interview would be lost, so anything that
  is not mono has its audio mixed to a 16 kHz mono WAV by `AVAssetReader`, which does
  mix (the same tone came through at full level).
- **Turns from the times.** A new turn starts at a pause of 1.5 s, at a pause of 0.7 s
  after a sentence, and at a sentence end once a turn has run 20 s, so an hour of
  unbroken talk reads as paragraphs (161 for the talk). Two things in the timings had
  to be allowed for: a full stop is often only heard when the next sentence starts, so
  it says nothing about when its word ended, and a space can arrive as a piece of its
  own, as before "£". A long file is recognised a stretch at a time, and a word where
  two stretches join can come out twice ("money money"): when the two copies overlap in
  time, which a word said twice cannot, one is dropped. That caught 15 across three
  real videos; a copy that only abuts the first is left, as it reads like "very, very".
- **Times the notes can copy.** The notes give each point its time. Shown the calls'
  transcript format, where minutes count on past the hour, Claude wrote "66:32" for
  what the app shows as "1:06:32", so a recording's lines are given to it with the
  app's own clock and it copies that.
- **Audio is deleted.** Each import works in `$TMPDIR/Listener/imports/<id>/`, which is
  deleted when the import ends, however it ends. A link's download, the mono copy and
  FluidAudio's own raw copy (230 MB for the hour, written to `$TMPDIR` itself) all go.
  One import runs at a time on the Mac, the app and the command line included: each
  holds a lock on a file beside that folder while it has audio on disk. Whoever gets the
  lock knows anything there is left over from a crash or a force quit, so the sweep at
  launch and before each import can never delete audio still being read, and a second
  import waits for the first. A file picked from disk is only read.
- **Imports wait for calls.** The fixture call was replayed at real speed with five
  quick answers, three times alone and three with the hour-long import looping beside
  it. Answers started as soon (medians of 0.43 to 0.72 s alone, 0.48 to 0.73 s beside
  an import), but the call's own speech recognition fell behind: a question's final
  text came 0.17 to 0.31 s after the press alone, and 0.26 to 2.3 s beside an import,
  over 0.6 s for six of fifteen. The words came out the same. So an import under way
  stops when a call starts, which deletes its audio, and starts again when the call
  ends. Dictation is left alone: recognising a minute of speech took 0.3 to 0.6 s
  beside an import against 0.3 s.
- **A pipe's lines, as they come.** `FileHandle.bytes` holds lines back until its buffer
  fills: the whole download's progress arrived in one burst when it ended. yt-dlp's
  output is read with a readability handler instead.
- **Notes for a recording.** The summarizer is the calls' with another prompt: what the
  recording is, its main points in order, and the claims and numbers worth checking,
  each with its time. A call's action items and follow-up email have no place here. The
  hour cost $0.07 on Sonnet (21k tokens in, 2.5k out).

### 2.14 Dictation: tidied ahead of the stop
A dictation is typed when Claude has tidied it, and Claude is nearly all of the wait. On
21 December 2026 four real dictations of 20 to 74 words took 1.4 to 2.8 s from the stop
to the text, and recognising the speech was 0.2 to 0.5 s of that. The same request sent
ten times took 1.43 to 1.74 s, so sending each one twice and taking the faster would gain
nothing, and a faster model costs accuracy (see `DictationSettings.model`). What is left
is to ask sooner: people finish speaking some while before they press fn.

- **At each pause**, 100 ms of quiet after speech, Parakeet transcribes the audio so far
  on a recognizer of its own. If no sound came while it did, those words go to Claude
  (`TidyAhead`). Speech starting again cancels the request.
- **At the stop**, if there has been nothing but quiet since the pause, its words are all
  there is to hear, and they stand. Quiet is judged more strictly than speech is: any
  sound 12 dB above the room counts, so a word too soft to start a turn is not lost, and
  only 60 ms of it is let by, for the click of fn itself. A transcription still running is
  waited for rather than started again.
- **Otherwise** the whole recording is transcribed, and that transcript decides. If it has
  the words the pause had, capitals and sentence punctuation aside, and the cursor is
  where it was, the pause's text is typed when it arrives. If not, the words are tidied
  afresh, in what is left of the time a tidy is allowed.

The pause's transcript is as good as the stop's: 40 fixture clips cut 0.12 and 0.25 s after
the last word, each against the same clip with 0.45 to 1.4 s of quiet or a key click at
the end, had the same words in 296 of 320 pairs, and the same text, character for
character, in 251. Neither version is the better one. Against the scripts, with
punctuation counted, the short tails made 9.5 to 9.7% errors and the long ones 9.1 to
10.2%, and in the 45 pairs that differed only in punctuation and capitals the pause's
text had 174 errors to the stop's 188. Tidied three times each, the 20 distinct pairs
came out with 68.7 errors from the pause's transcript and 68.3 from the stop's in 808
words and marks, and one transcript tidied three times gave the same text all three
times in 13 cases of 27, so the difference is well inside Claude's own.

Measured with Sonnet 5.5 through `listener dictate --file` at the speed the clips were
spoken, on five clips of 3 to 7 s and four of 17 to 31 s, each stopped 0.25 to 1.4 s
after its last word. Medians, from the stop to the text:

| Quiet before the stop | Short, at the stop | Short, ahead | Long, at the stop | Long, ahead |
|---|---|---|---|---|
| 0.25 s | 1.30 s | 1.15 s | 1.69 s | 1.53 s |
| 0.45 s | 1.30 s | 0.92 s | 1.90 s | 1.21 s |
| 0.8 s | 1.47 s | 0.59 s | 1.92 s | 1.02 s |
| 1.4 s | 1.38 s | 0.24 s | 1.64 s | 0.28 s |

The early text was used in 35 of the 36 runs; in the other Parakeet heard a name
differently at the stop. The saving is the quiet before the stop, less the 0.1 to 0.2 s
it takes to see a pause and whatever transcribing at the pause takes longer than at the
stop. The stop's own transcription was no slower for the one running at the pause: 0.08
against 0.09 s on the short clips, 0.15 against 0.22 s on the long. Stopped 0.12 s after
the last word, with the pause's transcription still running, the three longest clips
took 1.66 s against 1.61 s, inside the 0.3 s Claude's own time varies by.

- **Sonnet 5.6 is quicker still.** Fifteen made-up dictations, three times each, were
  tidied in 0.76 s at the median against 1.19 s on Sonnet 5.5. It left the last full stop
  or question mark off chat messages and notes, so the instructions now ask for it.
- **The cache pays for it.** The instructions are about 1,300 tokens and the same for
  every dictation, so they are cached: a tidy that reads them cost $0.0007 to $0.0013
  where it cost $0.0035 to $0.0047. A request cancelled when speech starts again costs
  what the model had read, about $0.0003. The long clips have silences of several
  seconds, in which a whole tidy was written and thrown away, and cost $0.0031 with
  their early tries. Cached and uncached requests were equally quick, so nothing is
  warmed ahead.
- **Abandoned requests are counted.** A request is paid for once the model has read the
  prompt, which `ModelEvent.started` reports with the tokens read, so the cost of a
  dictation that is typed includes the tries that came to nothing.
- **The cursor is where it was** if the 60 characters either side of it are the same. The
  whole 500 had to be, with the window's title, until 23 December, so a terminal that
  redrew a spinner, a clock or its title in the meantime threw the early text away.
  With no text beside the cursor, the title's words still have to match.
- **Nothing said is lost.** If the recognizer fails at the stop, or comes back with
  nothing, the last pause's words are typed. The microphone closes at the stop even while
  the recognizer is still opening, so what is said after the press isn't typed. Where a
  long dictation's stretches join, a word heard twice is kept once, as in imports.
- **fn acts sooner.** The second press starts dictation as it goes down, not as it comes
  up, and is taken back if another key joins it. A press held too long to be a tap also
  stops dictation, where it used to be ignored.
- **The times are logged.** Each dictation logs its settling and typing times, the quiet
  before the stop and how soon the microphone gave its first sound.
  `listener dictate --benchmark Fixtures` dictates every fixture line the same way each
  time, stopped after 0.25 to 1.4 s of quiet, and reports the medians and word errors.
- **A slow front app is asked once.** The cursor's surroundings are read at each pause,
  2 to 6 ms on the main thread. An app that takes over 50 ms is not asked again until
  the stop.
- **Not past two minutes.** Transcribing that much takes most of a second at every
  pause, for a head start few pauses are long enough to give.
- **Not done:** sending each request twice and taking the faster (ten identical requests
  took 1.43 to 1.74 s); transcribing only the audio since the last pause and joining
  the pieces (the same words as the whole in 3 clips of 9); typing the words as heard
  and replacing them with the tidied text (most dictation goes into a terminal, which
  can't dependably take text back); a faster model; stopping by itself after a silence;
  waiting at the stop for the microphone's last 100 ms (Parakeet v3 on a Linux CPU heard
  the last word of 35 fixture clips the same in 29 to 32 when they were cut off up to
  100 ms before its end, and in 32 with 1.4 s of quiet after it); typing a short clean sentence without
  asking Claude (rules strict enough to be safe let through 4 of those 35, and one of the
  4 read "happen again to morrow").

### 2.15 The interface: one sheet in a frame

Four earlier looks (indigo with hairlines, hairline cards with monospaced figures, white
tiles on grey, an ink sidebar with a saturated blue) had the same fault: a box around
everything, so nothing stood out, and a colour that meant "button". This one is meant to
read like an instrument: calm, exact, and lit only where something is happening.

- **One surface.** The main window is a solid frame, which is also the sidebar, around one
  sheet that holds everything. No cards or tiles, and no icon in a tinted square. A page is
  one column with a margin: a part's name in the margin, its content beside it
  (`MarginLayout`). Where the page is narrow the name goes above.
- **Structure from type and space.** The system face throughout: it is drawn for these
  sizes on a Mac's screen and covers every language a call can be in. Figures are set wide, so data
  reads as a readout; only in a column or on a clock do all digits have one width. A line is
  drawn only between rows of one list. A scroll bar that macOS keeps in view, as it does with
  a mouse, is a 6 pt bar with no track.
- **Three colours, one meaning each.** Cyan is the user's side: what they said, what is
  theirs to do, what they could say next. Red is recording, and nothing else. Amber is a
  problem. Buttons are the text colour, ticks and "ready" are grey.
- **A call has a picture.** Two rows of bars, the user above the line and the others below,
  one shape for the app icon, the menu bar, the live meter and each saved call's page.
- **The answer is the floating window.** One pane with no card inside it: a line that says
  audio is being captured, a line of the six answers, then the words at 17 pt. On glass they
  have a ground of their own, 84% white or 80% black: glass alone can go mid-grey over a
  page of the opposite colour, where the small words fell below 2:1. The window's opacity
  starts at 100%, because at 97% the page behind showed through the blur as sharp text.
  Clear has no blur to break up what is behind it, so its tint is 84% black: at 50% the
  words of a page behind ran into the answer's. Small text in this window is
  `secondaryText`, never the tertiary, which fell below 4.5:1 over a white page.
- **Motion says what changed.** 0.14 s for a state, a 0.28 s spring for a move, nothing for
  decoration. The three things that keep moving (recording light, live meter, placeholder)
  are Core Animation layers, so they cost the main thread nothing.

| Token (`Theme.swift`) | Values |
| --- | --- |
| Surfaces | `frame`, `sheet`, `field` for anything typed in, `hover` and `selection` washes, `glassGround` behind words on glass |
| Text | `text`, `secondaryText`, `tertiaryText`, each at least 4.5:1 on every surface it is used on; `onInk` on a filled button |
| Meaning | `accent`/`accentText`, `otherSide`, `recording`, `warning`, `found` |
| Type | 26 display, 15 heading, 17 answer, 14 prose, 13 row, 12 detail, 11 small; readouts 30 and 19, expanded |
| Space | 52 bar, 28 page inset, 120 margin and 20 gap, 760 page width, 300 list, 204 sidebar |
| Shape | 8 rows and fields, capsules for buttons, 18 floating window, 16 sheet (8 before macOS 26) |

`Buttons.swift`, `Controls.swift` and `PageLayout.swift` hold the parts every view is made
from. `swift run listener snapshot <folder>` pictures every screen and state, light and
dark, from the app's own windows with invented data; CI keeps them as the `screens`
artifact, and a change to a view is judged on those, not on the code. It fails when a page
is blank or two states that should differ come out the same. The command is in
debug builds only: its 2x screen and its pictures come from private parts of macOS. GitHub's
Macs draw glass as a flat colour, so how it looks over a real page has to be seen on a Mac.

### 2.16 Dictation to an AI agent: a second set of instructions
Most dictation goes to agents in a terminal, and people think aloud when they do it: the
request comes last, after the reasons. In the apps in `dictation.promptApps` the tidier
gets instructions that put the request first and keep everything said about it. They
share the clean-up rules with the ordinary ones, which are unchanged to the character
everywhere else.

- **Which app, not what was said.** The app is known before the request is sent, so
  nothing waits on a guess, and each set of instructions is the same every time and
  stays cached. Warp, cmux and Terminal are on; any app can be added by name or bundle ID.
- **It takes no longer.** 21 made-up dictations of 8 to 292 words, sent twice each to
  Sonnet 5.6 with each set, took 0.67 s at the median both ways. The instructions are
  about 600 tokens longer, read from the cache.
- **An answer is not a reason.** Asked only to put an answer to the agent before a new
  request, it took "it's just not even worth it", said about the agent's last idea, for a
  remark about the thing asked for next, in 5 of 7 tries. Terminals may not share what is
  on the screen, so the instructions now say that an opening verdict is about what the
  agent said. It then stayed one in 24 of 24, 18 of them on dictations not tried before.
- **Weak hedges can go.** "Maybe", "I think" and "I'm not sure" were kept every time. "I
  guess move it to the main menu" became "Move it", and an instruction naming "I guess"
  did not change that, so it was left out.
- **Not done:** headings and bold (a terminal shows the marks); asking the speaker about
  what they left vague, which the agent does better with the code in front of it; adding
  the checks or success criteria a prompt guide would suggest, as they would be ours.

## 3. Architecture

### 3.1 Modules

```
ListenerCore  (Foundation only, builds and tests on Linux)
  Audio/          AudioChunk, LevelMeter, WAV I/O, VoiceActivityDetector, AudioFramer,
                  GapFiller and the capture recovery logic
  Transcription/  SpeechToTextProvider protocol, the on-device rotating stream logic
  Transcript/     Turn, TranscriptSnapshot, TurnDetector, ConversationScript
  Answering/      LanguageModelProvider protocol, PromptBuilder, TranscriptWindow
  Dictation/      FnTapDetector, DictationRecorder, DictationTidier (the clean-up prompt
                  and the one for AI agents),
                  TidyAhead (tidying at each pause, checked at the stop),
                  DictationFormatting (lists as HTML), PressEnter (the spoken Return),
                  CorrectionFinder and LearnedDictionary (words learned from
                  corrections), DictationStats
  Metrics/        PriceTable, CostTracker, LatencyStats
  Session/        CallSession (the actor that wires everything), SessionStore,
                  SessionSummarizer, SessionEvent
  Import/         RecordingImporter (a link or a file to a saved recording),
                  ImportScratch (the temporary folder and its lock), RecordingTurns,
                  ImportQueue, VideoDownload (yt-dlp's arguments and output)
  Config/         Settings, SettingsLoader, secrets, paths
  App/            window and terminal state reduced from session events, hotkey parsing,
                  display formatting, the setup checklist logic
  Replay/, Fakes/ ReplaySource, ScriptedSpeechToText, ScriptedLanguageModel

GoogleSpeech  Speech-to-Text v2 streaming over gRPC (generated client), credentials
ClaudeAPI     Anthropic Messages API client with SSE streaming, retries and a second
              attempt for answers slow to start

ListenerMac   (macOS only)
  Capture/        MicrophoneCapture, SystemAudioTap, ScreenCaptureAudio, PCMConverter,
                  LiveAudioSources, CapturePermissions, DisplayCamera (the picture for
                  a screen answer)
  Speech/         AppleSpeechProvider (SpeechAnalyzer, macOS 26+), ParakeetSpeechProvider
                  (FluidAudio, for dictation and for recordings)
  Import/         running yt-dlp, a recording's audio as mono (AVFoundation), the
                  "Transcript ready" notification
  Network/        URLSessionStreamingTransport for ClaudeAPI
  Hotkeys/        RegisterEventHotKey wrapper
  Dictation/      fn event tap, DictationController, pasting, the capsule on screen,
                  sounds played off the main thread, CorrectionWatcher
  Secrets/        Keychain store and the standard secret chain
  UI/             floating NSPanel, SwiftUI views, menu bar item, CallModel

ListenerApp   the `listener` executable: the app with no arguments, plus the
              live, replay, sessions, summarize, transcribe, read-page, dictate, demo and
              secrets subcommands
```

### 3.2 Data flow

```
 Mic (AVAudioEngine) ----\                        +--> STT session "Me"   --\
                          +--> PCMConverter -------+                          +--> TurnDetector --> CallSession --> UI
 System audio (tap) -----/     16 kHz mono Int16  +--> STT session "Them" --/          |                 |
 Replay (WAV files) ----/      100 ms chunks                                         VAD end-of-speech    |
                                                                                                         v
 Hotkey (Sonnet) / Hotkey (Opus) --> CallSession --> PromptBuilder (system + window + interim) --> Anthropic SSE --> UI
                                            |
                                            +--> AnswerLatency: end of speech, STT final, hotkey, response begins, first token, done
 CostTracker: STT seconds per channel + LLM tokens (input, cache read, cache write, output) per model --> UI footer, session.json
 Stop --> Summary (Sonnet 5.6, full transcript) --> summary.md
```

Replay feeds WAV files through the same converter-to-chunk path at real-time pace (or
faster with `--speed`), so the whole pipeline, including latency logging, runs the same
way as live.

### 3.3 Key interfaces

The seams are protocols in ListenerCore: `AudioCaptureSource`
(`Audio/AudioCaptureSource.swift`), `SpeechToTextProvider` and `SpeechStream`
(`Transcription/SpeechToText.swift`), and `LanguageModelProvider`
(`Answering/LanguageModel.swift`). A `SpeechStream` that can say what it has heard before
it finishes is an `EarlySpeechStream`, which is what lets a dictation be tidied ahead.

Swapping Google for Deepgram is a new `SpeechToTextProvider`. Moving Claude to Vertex
AI is a new `LanguageModelProvider` (different base URL, auth and model naming) chosen
in config.

### 3.4 Concurrency

Swift 6 strict concurrency throughout. Capture sources call back on their own queues
and hand over `AudioChunk` values (plain value types). Each channel's STT stream runs in
its own task. `CallSession` is an actor that owns the transcript, turn detector and
metrics; the UI observes it through an `@Observable` model on the main actor. No locks
outside the capture edge.

### 3.5 Turn detection

Per channel. A local energy VAD on the 16 kHz stream gives a precise end-of-speech time
(needed for latency numbers; the STT provider's own timestamps are relative to stream
audio and arrive late). A turn ends when the STT final for the speech has arrived **and**
the VAD has seen `turns.silenceMs` of silence (default 700 ms). Consecutive finals from
the same speaker inside that gap merge into one turn. Thresholds live in settings and
replay mode makes tuning them repeatable.

### 3.6 Answer prompt

```
system:   role (make Me the best-informed person on the call), the "no invented
          specifics" rule, answer style (lead with the answer, short, speakable),
          who "Me" and "Them" are, the call type and its background   [cache breakpoint]
user:     <transcript> window of finalized turns, oldest first     [cache breakpoint]
          current interim text for each channel, marked as in progress
          the last three suggestions from the past five minutes, not to repeat
          for a screen answer: the task's plan and solution, any pages kept for the
          plan and the picture of the screen, each named, and the rules for a plan,
          a solution or a question
          "Help me with what is being asked or discussed." (Deep: "take more care")
```

### 3.7 Cost tracking

`PriceTable` lives in settings, so price changes need no code change. Per session we
record STT seconds per channel and, per model, input, cache-read, cache-write and output
tokens from each response's `usage`. The UI footer shows the running total; it is saved
in `session.json`. The API only says what an answer cost at its end, so one cut short, or
a draft nobody asked for, counts as the prompt it read and an estimate of the text it had
written. Thinking it had done is not known, so the true cost can be a little higher.

The main window's sidebar shows one figure for the month: calls, recordings and
dictation together, with the parts a click away (`MonthSpending`). A recording's cost is
its summary, since it is transcribed on the Mac. A dictation's is its tidying, with the
requests abandoned at pauses, added to the day's count in `dictation-stats.json` as it
is typed. One thrown away with Escape is not counted.

Rough cost of a one-hour call with Google speech-to-text:

| Item | Assumption | Cost |
| --- | --- | --- |
| Speech-to-text | 2 channels x 60 min x $0.016 | $1.92 (about $1.40 with silence skipping on "Me") |
| Quick answers, Sonnet 5.6 | 20 per call, about $0.007 each (measured on 5.5, same prices) | $0.13 |
| Deep answers, Opus 5.6 | 5 per call, about $0.025 each (measured on 5.5, same prices) | $0.13 |
| Summary, Sonnet 5.6 | 13k input + 1.5k output tokens | $0.04 |
| **Total** | | **about $2.20 per hour, over 85% of it speech-to-text** |

The LLM side is cheap enough that cost should not steer prompt design; latency should.

### 3.8 Storage, retention, privacy

- Sessions in `~/Library/Application Support/Listener/sessions/<date-time>/`:
  `transcript.jsonl`, `open-turns.json` (the turns still being spoken, so a crash loses
  none), `answers.jsonl`, `session.json` (settings snapshot, latency, cost),
  `context.json` (the call type and its documents), `summary.md`.
- Imported recordings are sessions too, in `~/Library/Application Support/Listener/
  recordings/`, with the link or file name they came from in `session.json`. Their audio
  is never kept: it is deleted as soon as it has been transcribed (section 2.13).
- Retention: sessions older than `storage.retentionDays` (default 30) are deleted at
  launch, calls and recordings alike.
- Raw audio is not saved unless `storage.saveAudio` is on (useful for making replay
  fixtures).
- Logging through Apple's unified logging (`os.Logger`) with transcript text and secrets
  marked private, so they are redacted from log output. Transcript text only leaves the
  machine to the configured STT and LLM providers.
- The screen is pictured once for each answer asked with it and never otherwise. The
  picture leaves out Listener's own windows, goes to the LLM provider with that request
  and is not written to disk; the saved answer only records that it had one.
- Dictation keeps no audio and nothing you dictate on disk. Its audio stays on the Mac
  (Parakeet or Apple, both on-device); the words, the app's name, its window title and up
  to 500 characters either side of the cursor go to Claude for tidying, from the first
  pause on, so a dictation thrown away with Escape may have been sent in part. After a paste the
  field is read for a minute, on the Mac only, to learn corrected names into
  `dictionary.txt`; only the learned words are sent, with later dictations. For the
  stats, `dictation-stats.json` keeps per-day counts of dictations, words and seconds,
  what tidying cost, and the words that went into each app, by its bundle ID and name.
  The last text typed is kept in memory for **Copy Last Dictation**.
- Secrets: Anthropic key in the Keychain (`listener secrets set anthropic`) or `.env`
  (gitignored). Google uses Application Default Credentials
  (`gcloud auth application-default login`) or a service account key file whose path is
  in settings. Keys are never logged.

### 3.9 Testing

- Unit tests (swift-testing) for turn detection, transcript window and token budget,
  prompt building, cost calculation, SSE parsing, WAV handling, settings loading.
- Provider clients tested against recorded responses (no network in tests).
- End-to-end replay test: fixture WAV pair -> real pipeline -> scripted fake STT and fake
  LLM -> assert transcript, turns, answer text, latency records and cost.
- Imports are tested with fake tools that write audio where the real ones do: the
  temporary folder is empty after a success, a failure mid-transcription and a cancel,
  a sweep clears what a killed import left, and the file imported is unchanged.
- `ListenerCore` tests run on Linux and macOS. Capture code has no unit tests; it is
  checked on real calls.

## 4. Next

Agreed after the first week of use, in this order:

1. **Echo warning.** When the mic hears the call (speakers instead of headphones), the
   same words land on both channels and every "Them" line comes back as "Me" too. Spot
   matching text on both channels within a second or two and say so.
2. **Memory across calls.** Include the last summary with the same contact, so answers
   know what was promised and what is still open.
3. **Bookmark hotkey.** Mark a moment mid-call; the summary puts marked moments first.
4. **Setup from the calendar.** Call type, attendees and agenda from the meeting invite.
5. **Answers without the hotkey**, opt-in: show the draft when a question is aimed at Me.
