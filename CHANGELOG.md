# Changelog

What changed for people who use Listener. The top section is the next version, the one in
[App/Info.plist](App/Info.plist); its text becomes the notes of the GitHub release
([docs/RELEASING.md](docs/RELEASING.md)), which keep the line breaks, so each entry is one line.

## 0.1.0

The first release.

- **Calls**: a live transcript of both sides, answers from Claude on a hotkey, a plan and a solution for the task on your screen, and notes with action items when the call ends.
- A call's cost includes an estimate for the answers you stopped or replaced.
- **Your screen**: a plan and its solution carry on while you ask for other answers, and the picture is of the display you are working on, even with a call filling another one.
- **Dictation** in any app: press fn twice and speak. Recognised on the Mac, tidied by Claude.
- **Prompt mode**: in Warp, cmux and Terminal, what you dictate is written up as a prompt for an AI agent, with what you want first, every limit and doubt kept, and nothing added. Choose the apps under Dictionary.
- Dictation starts as you press fn the second time. Text is tidied while you pause, so it is often ready as you stop, also in a terminal that redraws itself.
- A dictation keeps the words from before your last pause if speech recognition fails as you stop, and leaves out anything said after you stop.
- "Press enter" is only pressed in the app you were in when you stopped, so moving to another while the text is tidied can't send something there.
- English dictation works on macOS 15.
- Undo, after dictation learns from a correction, no longer removes a word that was in your dictionary before.
- A mistake in settings.json no longer has calls older than 30 days deleted when it says to keep them longer, and nor does a misspelt `storage` setting.
- What you had copied is back on the clipboard after dictating, also after two quick dictations.
- `listener dictate --benchmark` times dictation and counts its mistakes, to compare versions and settings.
- A call whose summary failed offers to write it again, instead of saying that Claude is writing it.
- **Recordings**: paste a link to a video or drop in a file for a timed transcript and notes.
- **Insights**: how much you dictate, how fast, and the time it saves over typing.
- **A picture of every call**: who spoke when, you above the line and them below it, with a mark where each answer was asked for. The same bars show who is being heard during a call.
- **Light and dark**, with stronger lines and text for Increase Contrast and less movement for Reduce Motion.
- Changing a setting no longer has Listener ask for a Google Cloud project when speech is recognised on this Mac.
- The floating window comes back when the display it was on is unplugged, and a long answer low on the screen scrolls instead of running off the bottom.
- New shortcuts and the floating window's opacity apply at once, also during a call.
- What you typed just before quitting is saved.
- A character in dictionary.txt that is not UTF-8 no longer loses the other words when one is added.
