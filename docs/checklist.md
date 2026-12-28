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
- [ ] Screen & System Audio Recording is asked on the first capture, not at launch.

## Microphone

- [ ] Each input listed in Settings records when selected.
- [ ] Unplugging the selected microphone falls back to the system input.
- [ ] Changing the microphone while dictating does not crash the app.
- [ ] With "Mute the speakers while dictating", a video playing aloud goes silent while
      listening and comes back at the same volume afterwards, also after Escape; the start and
      stop sounds are still heard; speakers already muted stay muted.

## Files (F2)

- [ ] "Transcribe a File…" opens the main window and transcribes the chosen files.
- [ ] Files dropped on the main window join the queue.
- [ ] Files dropped on the menu bar icon open the main window and join the queue.
- [ ] A file opened with Tympan from the Finder joins the queue.
- [ ] Several files are transcribed one after the other; the progress bar and the remaining time
      move; Cancel stops the running file and the next one starts.
- [ ] A click on a segment copies it; Copy takes the whole text; each export format opens in the
      application meant for it.
- [ ] An unsupported file is skipped with a message; a damaged file shows an error and the queue
      goes on.
- [ ] A dictation made while a file is being transcribed is inserted without waiting for the file.

## Application audio (F3)

- [ ] "Transcribe an Application…" in the menu and "Record an Application" in the main window
      list "Entire system" and the running applications.
- [ ] An application that is playing sound moves under "Playing sound now" within two seconds,
      and back under the others when it stops. A browser playing a video is found too.
- [ ] Screen & System Audio Recording refused: the window explains how to allow it. Granted:
      the recording starts (after a restart of Tympan if macOS asks for one).
- [ ] Start closes the window and shows the pill at the bottom of the screen, with the name,
      the elapsed time and a level meter that follows the sound. The pill can be dragged.
- [ ] Stop, from the pill or from the menu, opens the main window on the transcript a moment
      later, whatever the length of the recording.
- [ ] The transcript of a video played in a browser reads as continuous text, with no full
      stop in the middle of sentences, and can be exported.
- [ ] With one application chosen, the sound of another one is not transcribed.
- [ ] Tympan's own start and stop sounds never appear in the transcript.
- [ ] A dictation made during a recording is inserted at once, its pill shows above the
      recording pill, and the recording goes on.
- [ ] With "Mute the speakers while dictating", a dictation made during a recording does not
      leave a hole in the recorded transcript.
- [ ] With the history off, the transcript still opens in the main window after Stop.
- [ ] Putting the Mac to sleep during a recording, then waking it, ends or resumes the session
      without a crash.

## History (F5)

- [ ] "History" opens the same window. A file that finishes moves from the queue to the history.
- [ ] Dictations and files appear in the history with their date, source and duration.
- [ ] Search finds a word in the text or in the file name, whatever the case and accents.
- [ ] Copy, export, Delete and Delete All work; Delete All asks first.
- [ ] With "Keep nothing", new transcriptions are not stored.
- [ ] With "Keep dictations" off, dictations are not stored and files still are.
- [ ] Quitting Tympan in the middle of a transcription leaves the history and the settings
      intact (N10).

## Video and subtitles

- [ ] A transcript made from a video file plays the video: its picture is at the end of the
      player's bar, follows the playback and the speed, and the sound is heard once.
- [ ] A click on the picture takes it out into a floating window with no frame; it can be
      dragged and resized, its controls show under the pointer, and closing it puts the picture
      back in the bar. It stays open from one video to the next.
- [ ] "Subtitle Video" shows only for a video file, opens the editor on it, and pauses the
      player of the history.
- [ ] A video that was moved or renamed is still found; one that was deleted is asked for.
- [ ] On the timeline a subtitle is moved, trimmed, split, merged, added and removed; its edges
      snap to the words; a drag that leaves the visible part still ends.
- [ ] Each setting of the Text, Background, Speakers and Picture tabs changes the preview at
      once, with no flicker from one subtitle to the next.
- [ ] A speaker renamed or given a color in the editor changes in the transcript too, and the
      other way round.
- [ ] An upright video offers Upright and Wide, and the sizes of the export follow.
- [ ] An export shows its progress, can be cancelled, and is the size and the quality chosen;
      what was at its destination is still there after a cancelled export.
- [ ] The exported video looks like the preview, keeps its sound, and ends with the "Made with
      Tympan" card unless the Ending line switched it off.
- [ ] Quitting right after a change keeps it.

## Model (F6)

- [ ] Choosing Phonon-2.5 English offers the download, shows its progress, then loads the model.
- [ ] Switching back to Phonon-2.5 loads it again without a download.
- [ ] With "Unload when unused" set, the status becomes "Unloaded" after that time, and the next
      dictation or file works after a few seconds.

## Menu and windows (F4)

- [ ] No Dock icon.
- [ ] The menu shows: start or stop dictation, transcribe a file, transcribe an application,
      history, settings, about, quit.
- [ ] Every window opens in front of other applications.
- [ ] While a window is open, Tympan is in the Dock and in the Command-Tab switcher; with the
      last window closed, it is gone from both.
- [ ] The app works with two displays, with the menu bar on either one.

## General settings

- [ ] Permissions shows the real state of Microphone, Accessibility and Screen & System Audio
      Recording; "Allow…" on a refused one opens the right pane of System Settings.
- [ ] "Show in the Dock": "Always" keeps the icon with no window open, and a click on it opens
      the main window; "Never" removes it even with a window open.
- [ ] Storage shows the size of the models and of the history; "Show in Finder" opens the folder.
- [ ] "Show Again" opens the welcome window.

## First launch

- [ ] With no model installed, the welcome window downloads it, shows the progress and prepares
      it for the Neural Engine.
- [ ] The test field receives the dictated text.
- [ ] The last page says Tympan is ready; "Buy Me a Coffee" opens the donation page.
- [ ] After "Start Using Tympan", the welcome window does not come back at the next launch.

## System

- [ ] Putting the Mac to sleep and waking it leaves dictation working.
- [ ] CPU use stays below 1 % when idle (N5).

## Release

On a Mac that has never run Tympan, with the notarized disk image downloaded from the network:

- [ ] The image opens without a Gatekeeper warning; dragging Tympan to Applications works.
- [ ] The first launch shows only the usual "downloaded from the Internet" confirmation.
- [ ] The welcome window downloads the model, and the first dictation works.
- [ ] Microphone, Accessibility and Screen & System Audio Recording are each asked on first
      use, and stay granted after quitting and reopening Tympan.
- [ ] "Launch at login" works from the installed copy.
- [ ] About shows version 0.5.0, and "Acknowledgements…" shows the licences.
