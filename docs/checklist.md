# Manual checks

What the automated tests cannot cover. Run these on the built app before accepting a milestone
that touches the app.

## Dictation (F1)

- [ ] Hold mode: hold the shortcut, speak, release. The text appears at the cursor.
- [ ] Toggle mode: one press starts, the next one stops and inserts the text.
- [ ] Escape while listening cancels and inserts nothing; Escape works normally in other
      applications when Tympan is not listening.
- [ ] The text is inserted in TextEdit, in a browser text field and in a terminal.
- [ ] After a paste, the previous content of the pasteboard is back.
- [ ] Copy-only mode: the text is on the pasteboard and nothing is pasted.
- [ ] An utterance longer than 30 seconds is inserted in one go, with nothing missing.
- [ ] The menu bar icon changes while listening and while transcribing.
- [ ] The indicator at the bottom of the screen shows while listening, moves with the voice,
      shows "Transcribing…" afterwards, never takes the focus, and stays hidden when the setting
      is off.
- [ ] The start and stop sounds play, and stay silent when the setting is off.
- [ ] A 10-second dictation is inserted in less than 700 ms (N1). Settings shows the delay of the
      last dictation.

## Permissions

- [ ] Microphone granted: dictation works. The request appears on the first dictation, not at
      launch.
- [ ] Microphone refused: dictation is off and the menu explains how to allow it.
- [ ] Accessibility granted: the text is pasted at the cursor.
- [ ] Accessibility refused: the text is copied instead, and Settings says so.

## Microphone

- [ ] Each input listed in Settings records when selected.
- [ ] Unplugging the selected microphone falls back to the system input.
- [ ] Changing the microphone while dictating does not crash the app.

## Menu and windows (F4)

- [ ] No Dock icon.
- [ ] The menu shows: start or stop dictation, transcribe a file, transcribe an application,
      history, settings, about, quit.
- [ ] Settings, About and the welcome window open in front of other applications.
- [ ] The app works with two displays, with the menu bar on either one.

## First launch

- [ ] With no model installed, the welcome window downloads it, shows the progress and prepares
      it for the Neural Engine.
- [ ] The test field receives the dictated text.
- [ ] After "Done", the welcome window does not come back at the next launch.

## System

- [ ] Putting the Mac to sleep and waking it leaves dictation working.
- [ ] CPU use stays below 1 % when idle (N5).
