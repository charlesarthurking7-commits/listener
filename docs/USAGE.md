# Using Listener

Listener runs as a menu bar app with a floating window, or from the terminal. Both
capture your microphone and the Mac's audio, transcribe them separately, suggest an
answer when you press a hotkey, and save the call with a summary when you stop.

## First run

1. **Build and open the app.**

   ```sh
   scripts/run.sh
   ```

   This builds `build/Listener.app`, signs it and opens it. Its icon, two rows of
   bars back to back, appears in the menu bar, and until Listener is set up its main window opens
   on a setup checklist. After that nothing opens at launch: the floating window comes up
   when a call starts, on the right of your second display, or in the top right corner if
   you have one display.
   See the README for keeping permissions across rebuilds with a stable signing identity;
   once a certificate named `Listener Dev` is in your keychain, the build uses it.

2. **Speech-to-text.** By default (`speech.provider` is `"auto"`) Listener transcribes on
   the Mac with Apple's on-device recognition when your Mac supports it (macOS 26 and
   later): free, no account, and call audio is not sent anywhere for transcription
   (answers still go to Claude). Listener checks Apple's speech model for your language
   when it starts and macOS downloads it if needed; the checklist shows the progress.

   On older systems, or if you set `speech.provider` to `"google"`, it uses Google Cloud
   Speech-to-Text in the EU. Sign in once with Application Default Credentials and tell
   Listener your project:

   ```sh
   gcloud auth application-default login
   ```

   Then choose **Settings…** in the menu bar menu, pick **Google Cloud** under Speech, and
   fill in the project, or set it in `settings.json`:

   ```json
   { "speech": { "googleProjectID": "your-gcp-project-id" } }
   ```

   A service account key works too: set `speech.googleCredentialsFile` to its path. If the
   credentials file names a quota project, that project is used when `googleProjectID`
   is not set.

   Set `speech.provider` to `"apple"` or `"google"` to pin one regardless of the Mac.

3. **Answers (Anthropic).** Store your API key in the Keychain. The `listener` command
   is the binary inside the app, so from the repository folder run:

   ```sh
   build/Listener.app/Contents/MacOS/listener secrets set anthropic
   ```

   (The checklist shows this command with a **Copy** button that copies it with the full
   path, and
   [Running the command line](#running-the-command-line) shows how to make `listener`
   a command.) Paste the key and press Enter; it is not shown. Without a key the
   transcript works but answers and the summary are off.

4. **Permissions.** Until everything is in place, the main window's **Calls** page shows
   a setup checklist with a fix for each item, and the sidebar says **Setup needs a
   look**. Nothing is recorded until you press **Start**. On the first Start macOS asks
   for:

   | Permission | Used for | Where to change it |
   | --- | --- | --- |
   | Microphone | "You", and [dictation](#dictation) | System Settings > Privacy & Security > Microphone |
   | System Audio Recording | "Them" (default tap backend) | Privacy & Security > Screen & System Audio Recording, "System Audio Recording Only" |
   | Screen Recording | [Screen answers](#screen-answers), and "Them" with `capture.systemAudioBackend` set to `sck` | Same pane, "Screen & System Audio Recording" |
   | Speech Recognition | Only with `speech.provider` set to `apple`, and only if macOS asks | Privacy & Security > Speech Recognition |
   | Accessibility | [Dictation](#dictation) only: hearing fn and pasting | Privacy & Security > Accessibility |

   Calls don't need Accessibility: the hotkeys use `RegisterEventHotKey`, which macOS
   allows without it. If "Them" stays silent, the window warns you; it almost always
   means System Audio Recording is off for Listener. macOS gives apps no way to check
   that permission up front, so the checklist shows System audio as allowed once a call
   has heard the other side.

### Running the command line

The `listener` command is the binary inside the app bundle. Running it from the
bundle keeps one build for both:

```sh
alias listener="$PWD/build/Listener.app/Contents/MacOS/listener"
listener --help
```

`swift run listener ...` works as well. When a command captures audio from Terminal,
macOS asks for permission on behalf of your terminal app, not Listener.

## The floating window

The floating window is for calls. Setting up, call types, past calls and settings are in
the [main window](#the-main-window). It floats above other windows, appears on every
Space and over full-screen Meet or Teams, and never takes keyboard focus from them:
clicking its buttons leaves your call app active. Drag it by its bar; it reopens where
you left it, on the same display if it is still there.

It is a slim bar, sized to what it shows:

- **Between calls** nothing is on screen. **Show Window** in the menu bar, or
  Control-Option-H, brings up a bar with the call type, **Start** with its hotkey, the
  button that opens the main window and the one that hides this window. While setup is
  unfinished, **Finish setting up** takes the call type's place and opens the checklist.
- **During a call** it comes up by itself, however the call was started (the hotkey, the
  menu bar or the main window). Its first line has a pulsing red light with the call's
  time, small bars that move while someone is heard (you above the line, them below it),
  the transcript button, the button that hides the window and **Stop**, the red square.
  Its second line has the six answers to ask for, with the one on screen picked out.
- **After Stop** it says "Call saved" with the call's length, and **Open call** opens the
  call in the main window, where its summary appears once written, a minute or so later.
  The bar hides itself after 10 seconds, and stays while the pointer is over it.

Under the bar during a call:

- **The answer.** Appears when you press an answer hotkey, under a line with its kind
  (**Quick**, **Deep**, **Recap**, **Plan**, **Solution** or **Screen**), the time from
  the hotkey to the first word, the model, a copy button and a close button.
  A new answer takes its place, and the arrows beside the copy button, or
  Control-Option-[ and Control-Option-], step back and forward through the call's
  answers, so the one it replaced is never lost. When nothing has been asked of you, an answer starts with a note
  saying so and what is being discussed, then helps with it: it answers the question
  being worked through, or checks what was just said against what Claude knows itself
  and corrects it if it is wrong. The note then ends with the verdict, "which is
  right", "which is wrong" or "which I can't confirm", so you see it at a glance. It
  never just agrees: with nothing to add it gives the note alone. A quick answer can
  still follow the room on a detail it only half knows, so press Deep when it matters.
  Pressed again, it doesn't repeat what the last few answers suggested. A
  **Recap** reads the whole call so far, not just the recent part, and gives the gist,
  the main points, anything asked of you that is still open, and anything agreed. A
  placeholder shimmers until the first word arrives; words then appear as they stream,
  without moving. Lists, **bold** and code are formatted, with a block of code set apart,
  and notes in square brackets, which are for you and not to be said, are smaller,
  beside a rule, and start "For you". Copy takes the words to say, or the code alone when the
  answer has any, ready to paste into an editor; the notes are never copied. A failed
  answer offers **Try again**. Closing an answer that is still streaming cancels it, and
  the window shrinks back after.
- **Notes.** Warnings during the call, such as a silent channel or a capture restart, and
  the pages kept for the next plan. They go under the answer, so they never move it.

The transcript is always recorded and saved, and answers, recaps and the summary use it.
The transcript button shows it in a full window for the call, which you can resize from
any edge:

- **Transcript.** Turns are grouped by speaker under "You" (in cyan) or "Them", with the
  time they started. Text still being recognised is dimmed until it settles.
  Short fillers that speech recognition makes up in near silence ("Yeah.", "Okay.") are
  dropped when Listener heard no speech under them. The transcript follows the newest
  line; scroll up to read back and it stays where you are, with a **Jump to latest**
  button to return.

The window follows Light and Dark Mode. With Reduce Motion on, the light, the bars and the
answer placeholder stay still and answers appear without sliding; with Reduce Transparency
the background is solid; with Increase Contrast lines and small text are stronger.

### Window options

Under **Window** in the menu bar, and in the main window's **Settings**, General:

- **Move to Top Centre** puts the window just under the menu bar, near the camera, so
  reading an answer looks like looking at the person.
- **Transparency.** **Glass** (the default) is macOS's Liquid Glass, which frosts what is
  behind; over a plain white page it looks much like Solid, since there is nothing to
  blur. **Clear** doesn't blur: it is a dark tint under light text, deep enough to read over
  a page of words, that still lets movement and shapes behind it show. During a call it
  fades between answers until an answer arrives or the pointer is over it. **Solid** shows
  nothing behind.
- **Show Transcript During Calls** opens the full window, transcript included, for every
  call.
- **Hide During Screen Sharing**, off by default, leaves the floating window out when you
  share your whole screen in a browser call such as Google Meet in Chrome, and out of
  screenshots and recordings made with macOS. A small dot beside the menu bar icon shows
  it is on. It is not a guarantee: Apple no longer supports the setting behind it, and an
  app that captures the screen the older way still shows the window. The Zoom and Teams
  apps have not been checked, so before relying on it, share your whole screen and look at
  the preview. It does not hide the main window or the menu bar icon, nor a display
  mirrored to a TV or projector, or a camera pointed at the screen. Turn it off to take a
  screenshot of the window.

### Menu bar

The icon is filled while Listener is listening, with a small dot beside it
while the window is hidden from screen sharing. Its menu shows whether
Listener is listening and for how long, with **Open Listener** above it, then Start/Stop
Listening, the six answers (Quick, Deep, Recap, Plan, Solution and Screen) and New Plan with their hotkeys, the dictation
items, Call Type, Show or Hide Window, Window, Open Last Summary (after a call, in the main
window), **Calls**, **Settings…** and Quit Listener.
Quitting during a call stops and saves it first, and waits up to 30 s for a summary being
written; a summary cut off then is written the next time Listener starts. `kill`, or
Ctrl-C in the terminal that started the app, quits the same way (press Ctrl-C twice to
quit without waiting).

**Show Listener in the menu bar**, in Settings under General, takes the icon and its menu
away (`window.showMenuBarIcon`). Opening Listener again, from Spotlight or Finder, then
brings the main window back, the hotkeys still work, and macOS's orange microphone dot
still shows while Listener listens.

## The main window

**Open Listener** in the menu bar menu, the window button in the floating window, or
opening the app again from Finder or the Dock shows it. While it is open Listener is in
the Dock and the app switcher; close it and Listener goes back to the menu bar. **Show
Listener in the Dock**, in Settings under General, changes that: **Always** keeps it in
the Dock, and **Never** keeps it out even while the window is open (`window.showDockIcon`,
"always", "whileOpen" or "never"). With Never Listener has no menus at the top of the
screen and is not in the app switcher, so its menu bar icon, or opening it again, is the
way back to the window; its keyboard shortcuts still work. The window has six sections,
also under View with Command-1 to Command-6.

**Start call**, at the top right in every section, does what Start does and brings up the
floating window, where a call is run from: it stays on top of the call app. The menu
beside it picks the call type the next call uses. During a call the time and **Stop** take
their place, and the call is at the top of Calls as **This call**, with the six answers to
ask for, the latest one and the transcript as they come. Notices about the app, such as a
hotkey another app has taken or a summary that is ready, show near the bottom of the
sidebar, and under them what Listener has cost this month. The cost is one figure for
everything; click it for what it went on: calls, recordings and dictation.

- **Calls.** Every saved call, newest first, by day, leaving out calls where nothing was
  said. Each is titled by its summary (older calls by their type and date), with its
  type, time, length and how many of your action items are still to do. Search finds
  words in titles, summaries and transcripts, with every word of the search somewhere in
  the call, and shows the line that matched. A call's page starts with a picture of who
  spoke when, you above the line in cyan and them below it, with a mark wherever an answer
  was asked for. Under it are the call's length, how much of the talking each side did,
  the answers and the cost, then three tabs:
  - **Summary**: what the call was about, your action items and, under Waiting on
    others, everyone else's (tick them off; the tick is saved in `summary.md`), what was
    decided and what is still open, and the follow-up email, which **Copy email** takes. An item
    shared with you, or with no owner, counts as yours. A call without a summary can
    have one written there.
  - **Transcript**: every turn, with each suggested answer placed where you asked for it.
  - **Answers**: each answer with its model, speed and cost, and a Copy button.
  The menu beside the title shows the call in Finder, opens `summary.md` or the sessions
  folder, or moves the call to the Bin. While setup needs a look, the page shows the setup
  checklist until you pick a call, and **Setup needs a look** in the sidebar brings it back.
- **Recordings.** Videos and recordings you gave Listener to transcribe, kept apart from
  your calls (see [Recordings](#recordings)): a list like the calls', with the same
  search, and each one's summary and timed transcript.
- **Call types.** Each kind of call, edited in place (see [Call types](#call-types)):
  how answers should go, the brief and any stories (each opens in an editor here), and
  the background files, with how much of the 20k-token allowance they use. Drop files
  on it, paste text or a link, add a call type, or rename, duplicate or delete one.
  **Use for the next call** picks it for the next Start.
- **Dictionary.** The words dictation spells your way, learned or added, with what each
  was heard as, and dictation's own switches: tidying, prompt mode, lists, learning,
  sounds, the microphone and the recognizer.
- **Insights.** How much you dictate: the words, all time and this week, and the number
  of dictations; your speed in words a minute (from fn fn to fn, pauses included) next
  to typing at 40; the time that saves; the apps your words went into; and your streak,
  the working days in a row you've dictated on (a weekend without dictation doesn't
  break it), with a bar for each day of the last few months. Hover a day to see its
  words. Under them, the last 30 days of calls: how many, how long, the answers asked
  for and your to-dos still open. Dictation's counts are kept per day in
  `dictation-stats.json`, with each app's share and what tidying cost; never the words.
- **Settings.** Everything in `settings.json` that people change, as switches and menus:
  the floating window, answers and their models, speech, shortcuts (click one and press
  the new keys), storage and privacy, and the API key. Each change is saved to the file at
  once and checked the way loading checks it, so a change that would break it is refused
  with the reason.

## Call types

A call type says what kind of call is next and what Claude should know about it.
Everything in it goes with every answer, recap and summary of the call. Pick one beside
**Start call** in the main window, in the floating window's bar, or under Call Type in
the menu bar, and set each up on the main window's **Call types** page.

- **Call type.** Listener starts with one, Work call, which keeps to the general rules.
  Add your own for calls that should go differently: an interview, say, or a call where
  you are asked about a product and its reference is among the files. A call keeps the
  type it started with.
- **Files.** Drop files onto the page, or use **Add Files…**: PDF, Word, RTF, HTML and
  text. A scanned PDF has no text and shows "No text found". The x moves a file to the
  Bin.
- **Paste.** Copy some text, or a link, and press **Paste**. A link is read once, tidied
  by the quick model into the page's own content and saved as a file, with where it came
  from; check it before the call. Sites that need a sign-in, LinkedIn among them, can't be
  read; copy the text instead. `listener read-page <url>` shows what Paste would save.
- **Brief.** **Brief** on the page holds your own notes, saved as `brief.md`: who the call
  is with and what it is for.
- **Stories.** For a kind of call that needs them, such as an interview, **Add Stories**
  in the type's menu puts **Stories** on its page, saved as `stories.md`. It holds your
  answers to "tell me about a time" questions: one block per story, with a short name, a
  "Good for:" line listing the kinds of question it answers, and its situation, task,
  action and result. The "Good for:" line is what picks the right story mid-call.
  **Move Stories to Bin** in the same menu takes them off again.
- **Instructions.** Each type's **How answers should go**, saved as `instructions.md`,
  wins over Listener's general rules where they differ. **New call type** adds one, and
  each type's menu renames, duplicates or moves it to the Bin.

Each type is a folder under `~/Library/Application Support/Listener/Call Types/`, read
again at every Start, so changes in Finder or TextEdit count from the next call. Up to 20k
tokens of files go with each request. Listener writes them to Claude's prompt cache when
the call starts and refreshes it through quiet stretches, so even the first answer reads
them from there: a few pages of background cost about $0.0005 per quick answer and add
no noticeable time. Text in `<!-- comments -->` is left out.

When nothing has been asked of you, an answer opens with a note saying so, and what
follows it is labelled "If you want to chip in".

## Hotkeys

| Action | Default |
| --- | --- |
| Quick answer (Sonnet 5.6) | Control-Option-A (`ctrl+option+a`) |
| Deep answer (Opus 5.6) | Control-Option-Shift-A (`ctrl+option+shift+a`) |
| Plan for the task on your screen, then its solution; once there is a plan, show it again | Control-Option-P (`ctrl+option+p`) |
| New plan, for a new task | Control-Option-Shift-P (`ctrl+option+shift+p`) |
| Keep this page for the plan, when the task runs over several | Control-Option-K (`ctrl+option+k`) |
| Solution, written again | Control-Option-Shift-D (`ctrl+option+shift+d`) |
| Screen answer: what is being asked about your screen | Control-Option-D (`ctrl+option+d`) |
| Recap so far (Sonnet 5.6) | Control-Option-S (`ctrl+option+s`) |
| Previous answer | Control-Option-[ (`ctrl+option+leftbracket`) |
| Next answer | Control-Option-] (`ctrl+option+rightbracket`) |
| Start or stop listening | Control-Option-L (`ctrl+option+l`) |
| Show or hide the window | Control-Option-H (`ctrl+option+h`) |

Change them in `settings.json` under `hotkeys`, then restart Listener. A hotkey is
modifiers and one key joined by `+`:

- Modifiers: `ctrl`, `option` (or `alt`), `shift`, `cmd`.
- Keys: `a` to `z`, `0` to `9`, `space`, `return`, `tab`, `escape`, `f1` to `f12`, and
  `minus`, `equal`, `comma`, `period`, `slash`, `semicolon`, `quote`, `backslash`,
  `leftbracket`, `rightbracket`, `grave`.
- Every hotkey needs `ctrl`, `option` or `cmd`, except function keys. macOS 15 ignores
  hotkeys that use only `option` or `option+shift`, so Listener refuses those.

If another app already holds a combination, macOS refuses it and the window says so;
the menu still works. macOS's own shortcuts, and apps that watch the keyboard directly
rather than registering hotkeys, are not reported, so if a hotkey does nothing, pick
another.

## Screen answers

A quick or deep answer hears the call and nothing else. Three more answers work from a
picture of your screen, taken as you press: for a task you are doing on it, such as a
live coding round, or something someone is sharing.

| Press | What you get |
| --- | --- |
| Control-Option-P, or **Plan** | What the task on the screen asks for, in plain words you can say back to show you understood it, then how to go about it: numbered steps, what to check, and a question to ask. Then the solution starts on its own. Once the call has a plan, the same press brings it back. |
| Control-Option-Shift-P | A new plan and solution, for a new task. |
| Control-Option-K | Nothing yet: the screen as it is now is kept for the next plan, and the window counts the pages kept. |
| Control-Option-Shift-D, or **Solution** | The solution written again, for when the approach has changed since the plan. |
| Control-Option-D, or **Screen** | An answer to what was just asked about the screen, or what the code needs next. |

- **The plan comes first and the solution follows.** When the plan is written, the
  solution starts by itself from the same picture and keeps to the plan's steps. It is
  written in the background: the plan stays on screen, a line under it says "Writing the
  solution" then "The solution is ready", and other answers can be asked for meanwhile
  without stopping it. Press **Show**, or step to it with Control-Option-].
- **Other answers don't stop a plan either.** Ask for one while the plan is being written
  and the plan carries on behind it, with its solution to follow. Press Plan to bring it
  back. Escape while it is on the card stops it.
- **A question knows the plan and the solution**, however long ago they were written,
  until you ask for a new plan. It answers what was asked, such as "why did you do it
  that way?", and doesn't write the solution out again: step back to it instead.
- **Code on the screen that is not that solution is checked against it.** When you wrote
  it yourself, or the pad's own assistant did, a press says whether it does the task and
  names each bug with its line and the fix. A correct step done another way is left alone.
- **Anything that stops the code running comes first**, such as stray text pasted in
  with it, before any word about whether the code does the task.
- **A call keeps its plan.** Pressing Plan again, or Control-Option-P, brings the plan back
  and asks for nothing: a plan made later would see only what is on the
  screen by then, which may no longer be the task.
- **A plan needs its picture.** If the screen cannot be pictured, the plan fails and says
  why, and the next press of Plan asks again. A question or a solution goes without the
  picture and says so.
- **A new plan is a new task.** Control-Option-Shift-P, or **New Plan for My Screen** in
  the menu, forgets the plan and solution before it and stops a solution still being
  written. Have the task on screen when you press it.
- **A task on more than one screen is kept a page at a time.** When the task is longer
  than the screen, or its data or a second file is in another tab, press
  Control-Option-K on each page you are about to leave, then ask for the plan on the
  last one. The plan reads the kept pages and the screen together, and so does its
  solution, including one written again, which is also sent the screen the plan was made
  from. Up to six pages are kept; the cross on "2 pages kept for the plan" forgets them,
  and a plan that fails or is stopped hands them to the next. Each page is another
  picture to send, so the plan and solution start a little later.
- **A question sees only the screen as it is.** It knows what the kept pages said through
  the plan and the solution. For anything they leave out, have that page on screen when
  you press.
- Only what is visible counts. Keep the code being asked about on screen, not scrolled
  away or in another tab. When part of a task is cut off, the plan is told to end by
  saying which.
- **It need not be code.** For a spreadsheet the solution is the formulas, each under the
  cell it goes in; for figures or a written question, the answer and its working.
- Nothing is pictured at any other time, and the other answers never look at the screen.
  The picture leaves out Listener's own windows and is not saved with the call.
- The plan and the solution run on the model under **Plan and solution** in Settings
  (`answers.deepScreen`), which thinks harder than a deep answer: about ten seconds for
  a plan and twenty more for the solution on a data-wrangling task, and a minute or more
  on a hard problem.
- It needs Screen Recording. In **Settings**, under Answers, press **Allow…** beside
  "Answers from your screen", turn on Listener under Screen & System Audio Recording,
  then quit and reopen Listener. macOS only applies it after a restart, so do this
  before the call you want it on. Without it, the answer still comes, from the call
  alone, and a notice says the picture was missing.
- The display pictured is the one with the window you are working in: the front window of
  the frontmost app. With a call and a task in two windows of one browser, click in the
  task's window before you press. Sharing your whole screen on the call changes nothing:
  the picture is taken by your Mac, not the call.

## Recordings

Listener also transcribes things you were not on a call for: a video from a link, or an
audio or video file. They live in the main window's **Recordings** section, never among
your calls.

- **A link.** Press **Import**, paste the link and press **Transcribe**. Links are
  fetched with [yt-dlp](https://github.com/yt-dlp/yt-dlp), which has to be installed
  (`brew install yt-dlp`): YouTube and most video sites work, one video at a time, not a
  playlist. Only the audio is downloaded where the site offers it on its own. A private
  or removed video fails with the site's reason.
- **A file.** Press **Import**, then **Choose a File…**, or drop files anywhere on the
  Recordings page: mp4, mov, m4a, mp3 or wav. The file is only read, never moved or
  changed.
- **In the background.** Imports run one at a time, in the order you added them, whether
  or not the window is open. The one running shows at the top of the list with how far
  it has got and **Cancel**; one that failed stays there with the reason until you
  dismiss it. An hour of talk takes a few seconds to download and about ten to
  transcribe.
- **Calls come first.** Imports wait while a call is running, so its transcript is
  never slowed. One under way when a call starts is stopped, shows "Waiting for the
  call to end", and starts again from the beginning afterwards.
- **When it is ready**, macOS shows a notification, "Transcript ready", which opens the
  recording when clicked. Listener asks for permission to send it with your first
  import; without it, the sidebar says so instead.
- **What you get.** The recording is titled by the video's own title, or the file's
  name, with its link or file name under it, and has two tabs:
  - **Summary**: what the recording is and covers, its main points in the order they
    come up, and the claims and numbers worth keeping or checking, each with the time it
    was said. Written by Claude once the transcript is saved; without an API key the
    recording is saved without one, and **Write the Summary** adds it later.
  - **Transcript**: everything said, in paragraphs that start at each pause, each with
    its time. Speakers are not told apart.
- **On the Mac.** Speech is recognised by Parakeet Ultra, the model dictation uses, in
  English. It downloads once (about 600 MB) if dictation has not fetched it already.
- **Audio is not kept.** What a link downloads, and any copy made of a recording's audio
  to read it, is deleted as soon as it has been transcribed, and equally when an import
  fails or is cancelled. If Listener is force quit mid-import, the leftovers are deleted
  the next time it starts. `storage.saveAudio` does not apply here.
- **Kept as long as calls.** A recording's transcript and summary are deleted with old
  calls, after `storage.retentionDays`.

From the terminal:

```sh
listener transcribe "https://www.youtube.com/watch?v=..."
listener transcribe ~/Movies/offsite.mp4
listener transcribe talk.m4a --no-summary     # the transcript alone, no API key needed
```

It prints how far it has got, then the title, how long each step took and the folder the
recording was saved in. Control-C cancels and deletes the audio. An import running in the
app is waited for first: one runs at a time on the Mac.

## Dictation

Press **fn** twice quickly, in any app, and speak; it is listening from the second press.
Press **fn** once more to stop: what you said is tidied up and typed where the cursor is. **Escape** while dictating, or while
it is being tidied, throws it away. A small capsule at the bottom of the screen shows the
microphone level while it listens, then ripples while it works.

- **Speech** is recognised on the Mac by Parakeet Ultra, an open model that runs on the
  Neural Engine and made about a third fewer word errors than Apple's on the test calls.
  It downloads once (about 600 MB, into `Models/` in Listener's folder) and loads at
  launch; until it is ready, and for languages other than English, Apple's on-device
  recognizer stands in on macOS 26 and later (`dictation.recognizer` picks one for
  good). Audio comes from the Mac's own microphone (`dictation.microphone`), so AirPods
  keep playing in high quality instead of dropping into their call mode. The audio never
  leaves the Mac.
- **Tidying** is done by Claude Sonnet 5.6, for $0.001 to $0.004 a dictation: least when
  one follows another within five minutes, while Claude still has the instructions in
  its cache. It drops fillers ("um", "you know") and stutters, keeps only
  your correction when you change your mind ("at 3, no, 4") and only the finished
  version of a sentence you started again, punctuates, writes numbers
  and times the usual way, and lays the text out for the app in front: an email gets its
  greeting, paragraphs and sign-off on their own lines, a chat message stays short, and
  things said as a list become one. Spoken "new paragraph", "full stop" and "bullet point"
  work too, as do "scratch that", "never mind" and "I mean". Say "at Ed" to tag someone
  and it is written "@Ed"; it goes in as text, so it isn't picked from the app's list of
  people the way a mention you type is. It keeps your words and never
  answers a question you dictate. Without an API key, or if Claude is slow or fails, the
  words are typed as heard.
- **Prompt mode, for AI agents.** In Warp, cmux and Terminal, what you say is written up
  as a prompt instead of a message: what you want done comes first, even if you got to it
  last, then the reasons and limits that go with it, each said once. If you were
  answering the agent, your answer stays in front. Every requirement stays, a doubt stays
  a doubt, a question stays a question, and nothing you didn't say is added. A short
  reply is only tidied; a long one with several tasks gets a list. "Package dot json" is
  written `package.json`, and files the agent has just named are spelt as they are on the
  screen, where the terminal shares its text. Choose the apps under **Dictionary**,
  **Prompt mode**, which lists every app you have dictated into, or in
  `dictation.promptApps` by name or bundle ID; an empty list turns it off.
- **It starts before you stop.** Claude takes a second or two to tidy a dictation, so
  Listener doesn't wait for the stop to ask. Each time you pause it works out what you
  have said so far and sends that to be tidied, and drops it if you carry on. When you
  stop with nothing but quiet since, the text tidied at your last pause is typed as soon
  as it is ready. Pressing fn half a second after your last word, the text arrives about
  1.1 s later, against 1.4 s with this off; 0.8 s after, about 1.0 s against 1.6 s; a
  second and a half after, about a quarter of a second against 1.6 s. (Measured with
  Sonnet 5.5; Sonnet 5.6 tidies in about two thirds of the time.) If you said more, or the
  cursor moved, the words are tidied from scratch, so what is typed is never based on less
  than everything you said. The pause before the press is time already being used, so
  there is no need to rush it. A dictation thrown away with Escape may already have had
  its words up to the last pause sent to Claude. `dictation.tidyAhead` turns this off;
  dictations over two minutes are tidied at the stop only.
- **Context**: Claude also gets the app's name, its window title and up to 500
  characters either side of the cursor, where the app shares them. That is how a reply
  gets the names in the email above it right, and how dictating into the middle of a
  sentence carries it on rather than starting a new one. Password fields are never read.
- **Lists** paste as real bulleted or numbered lists wherever the app takes formatted
  text: Outlook, Teams, Slack, Gmail, Notes, Mail, Word. Terminals, code editors and
  plain text boxes get the same text with "- " and "1." lines. Text without a list always
  pastes plain, so it takes on the style at the cursor (`dictation.formattedLists`).
- **Pasting** goes through the clipboard, which is put back a second later. If the text
  went somewhere unexpected, **Copy Last Dictation** in the menu bar menu has it.
- **Press enter** at the very end ("see you then, press enter") presses Return once the
  text is in, which sends a chat message; "press enter" on its own just presses Return.
  Neither happens if you have moved to another app since you stopped.
  Anywhere else in what you say, it is typed as words.
- **It learns your words.** For a minute after pasting, Listener reads the field the
  text went into. When you fix a name or term it got wrong ("Shavani" to "Shivani",
  "fix" to "FIX", "Kestrel Moore" to "Kestrelmoor") it learns the spelling, says so in
  the capsule with **Undo**, and uses it from the next dictation on. Rewording and fixes
  to ordinary words are left alone. The words live in `dictionary.txt` in Listener's
  folder, one per line with what it was heard as. The main window's **Dictionary** shows
  them, newest first: forget one there, add your own, or open the file and delete a
  line. Apps that don't share their text through Accessibility can't be learned from.
  The field is read on the Mac only; just the learned words go to Claude, with later
  dictations. `dictation.learnWords` turns it off.
- **Names and terms** can also go in `dictation.vocabulary`, for example
  `["Ashgrove", "MT5", "Robin Hale"]`. Your `answers.context` is used too.

Set up, once:

1. Allow Listener under System Settings > Privacy & Security > Accessibility. Listener
   asks the first time it starts, and starts listening for fn as soon as it is allowed.
2. In System Settings > Keyboard, set **Press 🌐 key to** to **Do Nothing**, and pick a
   Dictation shortcut that does not use 🌐. Otherwise macOS opens the emoji picker or its
   own dictation on the same presses.

Dictation is off during a call, which has the microphone. Try it without pasting
anything:

```sh
listener dictate                                    # from the microphone, until Return
listener dictate --file note.wav --app "Microsoft Outlook"
listener dictate --text "um so I'll send it on friday no thursday" --app Slack
```

With a file it dictates at the speed the file was spoken and stops where the file ends, so
the quiet at the end of the file stands for how long you take to press fn. It says how
long after the stop the words were settled and the text was ready to type, whether it had
been tidied ahead, and how soon the microphone opened. The app logs the same line, never
the words, for every dictation:

```sh
log show --last 7d --predicate 'subsystem == "local.listener" && category == "dictation"' | grep Dictated
```

To compare two versions, Macs or settings, dictate the same lines with each. This takes
about four minutes and a few cents, and ends with the median times for each length of quiet
before the stop and how many words came out wrong:

```sh
listener dictate --benchmark Fixtures
```

## Live in the terminal

```sh
listener live
```

Settled turns print once with their time and speaker. What someone is saying right now
sits on the last line and updates in place.

| Key | Does |
| --- | --- |
| Enter | Quick answer |
| d, then Enter | Deep answer |
| p, then Enter | Plan for the task on your screen, then its solution |
| k, then Enter | Keep the screen as it is for the next plan |
| c, then Enter | The solution, written again |
| s, then Enter | An answer about what is on your screen |
| r, then Enter | Recap so far |
| q, then Enter | Stop and save |
| Ctrl-C | Stop and save. Press it again to quit without waiting. |

The answer streams below the transcript, followed by its first-token time and cost.
Capture restarts (for example after switching headsets) and on-device model downloads
show as dimmed lines.

## Demo

```sh
listener demo                                  # a recorded call in the window, answers from Claude
listener demo --scripted-answers               # canned answers: no API key, Keychain or network
listener demo --call Fixtures/leverage-mirroring
listener demo --open calls --appearance dark   # the main window too, in dark mode
listener demo --open recordings                # on its Recordings section
```

Opens the app with a recorded call in place of your microphone and system audio. Press
**Start** and it plays into the window as if it were live, so every part of the window
can be tried without a call. Nothing on the Mac is captured.

## Replay

Replay plays two recordings through exactly the same pipeline as a live call. It is how
to try the app without a call, compare settings, and measure latency.

```sh
listener replay me.wav them.wav
listener replay me.wav them.wav --script call.json --speed 4
listener replay me.wav them.wav --ask-at 12.5,30,1:05 --tier quick
listener replay me.wav them.wav --ask-at 0:24 --call-type "Work call"
listener replay me.wav them.wav --ask-at 8,10,12,1:30 --ask keep,keep,plan,screen \
    --screens readme.png,readme-2.png,data.png
```

- The recordings are 16 kHz, 16-bit PCM WAV files, such as the `me.wav` and `them.wav`
  that `storage.saveAudio` writes. A stereo file is mixed to mono. Convert other rates
  first: `afconvert -f WAVE -d LEI16@16000 -c 1 in.wav out.wav`.
- `--script call.json` takes the words from a script instead of speech-to-text, so the
  transcript is fast and the same every time. The format:

  ```json
  {
    "title": "Fill dispute",
    "lines": [
      { "speaker": "Them", "start": 1.2, "end": 4.0, "text": "We saw slippage on the 14:02 fills." },
      { "speaker": "Me", "start": 4.6, "end": 6.1, "text": "Which account was that?" }
    ]
  }
  ```

- `--speed N` plays N times faster than real time (up to 20).
- `--ask-at` asks for an answer at each time in the recording (seconds, or
  minutes:seconds), as if you had pressed the hotkey. `--tier deep` uses the deep model
  and `--tier recap` asks for recaps.
- `--ask` says what each of those times asks for, in place of `--tier`: `quick`, `deep`,
  `recap`, `plan`, `keep` (a page for the plan), `solution` or `screen`. One word asks
  the same every time; a list gives one per time, earliest first.
- `--screens` gives pictures (PNG or JPEG) to stand in for your screen, which a replay
  otherwise has none of. Each screen answer and each kept page takes the next picture,
  and the last one stays up. Leave the recordings running long enough for the answers:
  a replay stops at the end of the audio, and a solution can take a minute.
- `--call-type "Work call"` uses that call type's instructions and files, as Start does
  with the one picked in the window. A path to a folder laid out the same way works too.
  `listener live` takes it as well.
  At the end a table shows, per answer, the time from the end of speech and from the
  hotkey to the first token and to the end, the cost, and the medians against the 1.5 s
  target.

Replays are saved like any other call.

### Comparing speech engines

`Tools/SpeechBench` runs one side of a saved call through Apple's on-device model and
the open Whisper and Parakeet models, on the Mac, and reports words caught, repeated
words, the time each engine adds after a pause and, given a typed reference, the word
error rate. Turn on `storage.saveAudio` for the call first. See
[Tools/SpeechBench/README.md](../Tools/SpeechBench/README.md).

## Saved calls

Each call is saved in its own folder under
`~/Library/Application Support/Listener/sessions/` (or `storage.directory`):

| File | Contents |
| --- | --- |
| `transcript.jsonl` | One settled turn per line |
| `open-turns.json` | During a call, the turns still being spoken. Left behind only if Listener crashed or was force quit; `listener summarize` and `listener sessions` read it |
| `answers.jsonl` | One answer per line, written as each one ends |
| `session.json` | Settings used, answers with their latency (per tier) and cost, total cost. Rewritten every 30 s during a call |
| `summary.md` | Summary and action items, written after the call is saved |
| `context.json` | The call type and documents the call started with |
| `me.wav`, `them.wav` | Only with `storage.saveAudio` on |

```sh
listener sessions                 # newest first, with length, turns, cost and summary
listener summarize "<folder name or path>"   # write summary.md again
```

Recordings are saved the same way, each in a folder of its own under
`~/Library/Application Support/Listener/recordings/` (or `storage.recordingsDirectory`),
with the link or file they came from in `session.json` and never any audio.

Calls and recordings older than `storage.retentionDays` (30 by default, 0 keeps them
forever) are deleted when Listener starts.

## Settings

Listener reads `~/Library/Application Support/Listener/settings.json`, or the file given
with `--settings`, which the app and every command that uses settings accept. The main
window's **Settings** changes it for you, a value at a time, and **Open settings.json**
at the bottom of its list opens it, creating a starter file with the values people
change most. The file only needs the values you want to change: anything left out keeps
its default, at every level.
[`settings.example.json`](../settings.example.json) lists every option with its default.

| Section | What it controls |
| --- | --- |
| `speech` | Provider (`auto` by default: on-device where supported, else Google; or `google`, `apple`, or `fake` for scripted replays), Google project, location, endpoint, model (`chirp_3`), language (`en-GB`), endpointing sensitivity, credentials file, stream rotation, silence skipping |
| `turns` | When a pause ends a turn: `silenceMs`, the voice activity threshold, minimum speech length |
| `answers` | The `quick`, `deep`, `deepScreen` and `recap` models (model, effort, thinking, max tokens), transcript budget, and `context`: who you are and what your calls are about |
| `summary` | Whether to write a summary, and its model |
| `capture` | System audio backend (`tap` or `sck`), echo cancellation for calls on speakers |
| `storage` | Sessions folder, recordings folder, retention in days, whether to keep a call's audio |
| `hotkeys` | The twelve hotkeys |
| `window` | Always on top, opacity, Dock icon, menu bar icon |
| `dictation` | Whether fn fn dictates, the microphone (`built-in` or `default`), the recognizer (`parakeet` or `apple`), tidying, its model and whether it starts at each pause (`tidyAhead`), the apps where it writes prompts for AI agents (`promptApps`), formatted lists, learning words from corrections, vocabulary, sounds |
| `prices` | Dollars per million tokens per model and per minute of speech-to-text, for the cost display |

The window reads the file again on every Start, so changes apply to the next call.
Hotkeys, always-on-top and opacity changed in **Settings** apply at once, also during a
call; edited in the file, hotkeys and always-on-top need a restart.

Mistakes are reported with the key that is wrong, for example
`storage.retentionDays should be a whole number, but is "thirty"`. Unknown keys, such as
a typo, are ignored with a warning; a typo under `storage` also stops old calls being
deleted until it is fixed, unless `storage.retentionDays` is set. If the file has an
error when the app starts, the app opens with defaults and shows the error; Start stays
blocked until it is fixed.

## API keys

Listener looks for `ANTHROPIC_API_KEY` in this order and uses the first it finds:

1. The Keychain: service `Listener`, account `ANTHROPIC_API_KEY`
   (`listener secrets set anthropic`, `listener secrets delete anthropic`).
2. The environment variable `ANTHROPIC_API_KEY`.
3. A `.env` file in the current directory.
4. `~/Library/Application Support/Listener/.env`.

Or paste it in the main window, under **Settings**, API key, which saves it in the
Keychain (item 1).

`.env` files hold `KEY=value` lines; quotes and `#` comments work as in a shell.
`listener secrets status` shows where the key was found without printing it. Keys are
never written to logs.

After a rebuild, macOS asks once whether Listener can read its Keychain item: type your
login password, then choose Always Allow. The `Listener Dev` identity keeps Microphone and
System Audio Recording across rebuilds, but not this: the Keychain only trusts an app
across builds when Apple issued its certificate. To avoid the prompt while developing,
keep the key in `~/Library/Application Support/Listener/.env` instead.

## Where files go

| Path | What |
| --- | --- |
| `~/Library/Application Support/Listener/settings.json` | Settings |
| `~/Library/Application Support/Listener/.env` | Optional API keys |
| `~/Library/Application Support/Listener/sessions/` | Saved calls |
| `~/Library/Application Support/Listener/recordings/` | Transcribed recordings |
| `$TMPDIR/Listener/imports/` | A recording's audio while it is being transcribed; empty otherwise |
| `~/Library/Application Support/Listener/Call Types/` | Call types: instructions, files and briefs |
| Keychain, service `Listener` | Anthropic API key |
| `~/.config/gcloud/application_default_credentials.json` | Google credentials from `gcloud` |

## Troubleshooting

- **"Them" is silent.** Turn on Listener under Privacy & Security > Screen & System Audio
  Recording, then Stop and Start. With headphones, check the call's audio actually plays
  on this Mac. After a rebuild with an ad hoc signature the switch can show as on while
  macOS no longer applies it to the new build; run `tccutil reset All local.listener`
  and press Start again so macOS asks afresh (this resets Listener's microphone access
  too).
- **"Them" is gibberish while "You" is fine.** Check the log for "audio arrives at":
  Listener measures the rate the Mac's audio really arrives at and corrects it when Core
  Audio misreports it, as it does for AirPods in call mode. "Them formats" lines show
  what Core Audio reported at each start.
- **"You" picks up the other side.** You are on speakers. Use headphones, or set
  `capture.voiceProcessing` to `true`.
- **No microphone with the lid closed.** The built-in mics are off in clamshell mode;
  plug in a headset or USB mic.
- **fn fn does nothing.** Check that Listener is on under Privacy & Security >
  Accessibility; the menu bar menu shows **Allow Dictation in Accessibility…** while it
  is not. After a rebuild with an ad hoc signature, remove Listener from that list and
  add it again. Keyboards that handle fn themselves, as some Logitech ones do, never
  tell macOS about it.
- **A screen answer says it went without the picture, or a plan that it needs one.** Turn
  on Listener under Privacy & Security > Screen & System Audio Recording, then quit and
  reopen Listener. macOS asks to confirm this access again from time to time.
- **A link can't be fetched.** The reason on the import's row is yt-dlp's own. Sites
  change often, so an old yt-dlp is the usual cause, and the row says so when yours is
  three weeks old or more and the site refused it: `brew upgrade yt-dlp`. A video that
  needs a sign-in can't be fetched; download it yourself and import the file.
- **A hotkey does nothing.** The window lists hotkeys that could not be registered.
  Pick another combination in `hotkeys`. macOS's own shortcuts win without telling
  Listener, so avoid the ones listed under System Settings > Keyboard > Keyboard
  Shortcuts; Control-Option-Space, for example, switches input sources. Window managers
  such as Rectangle also use Control-Option combinations.
- **Answers are off.** `listener secrets status` shows whether the key is found.
- **Anything else.** Listener logs what it does (calls starting and stopping, each
  answer's latency, tokens and cost, capture restarts, warnings and errors, never what
  was said) to the macOS log. Watch it live while you reproduce the problem:

  ```sh
  log stream --predicate 'subsystem == "local.listener"' --level info
  ```

  Afterwards, `log show --last 1h --predicate 'subsystem == "local.listener"'` still
  has the starts, stops, warnings and errors; macOS keeps the per-answer lines only
  while streaming, but they are also in each call's `session.json`. Device names and
  file paths show as `<private>`.
