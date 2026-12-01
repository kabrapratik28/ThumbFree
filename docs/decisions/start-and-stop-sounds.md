# Start and stop sounds

Date: 2026-12-01. This record describes the Android app.

## Decision

The bubble plays a start sound when the microphone is ready and a stop sound when the recording has closed, so you hear
when ThumbFree starts and stops listening without looking at it. The sounds are off until you turn them on in Settings >
Sounds. That section also sets:

- the volume, 10 to 100 percent in steps of 10 (50 percent until you pick);
- the sound set, Drop (until you pick) or Tick;
- Play the sounds, which plays the start sound and then the stop sound as the screen shows them.

While the switch is off, the section shows only the switch. The four WAV files in `android/app/src/main/res/raw/` (a
start and a stop sound for each set) are ThumbFree's own, made from scratch by `tools/make-sounds.py`, so no
third-party audio ships and nothing needs a notice or a credit. The sounds add no permission, no network use and no
dependency (`ManifestContractTest` and `NetworkRegressionGuardTest` stay green).

## The sounds

- **Drop**, the default: a short bloop that rises to start (0.35 s) and falls to stop (0.36 s).
- **Tick**: a soft wooden tick to start (0.11 s) and two lower ticks to stop (0.18 s).

Both were picked by ear on a Pixel 10 on 2026-12-01, from eight sets: Marimba and Pop, the sets first planned, which
were MIT-licensed files from another project, and six made from scratch. Drop was the first choice, so it is the
default. Besides how they sound:

- Nothing third-party ships with them: no license to carry, no notice and no line in Settings > About.
- They are shorter than Marimba and Pop (0.53 to 0.79 s), so a start sound covers less of what you say and a stop
  sound is over sooner.
- A script makes them, so they can be changed, and the files can be checked against it.

`tools/make-sounds.py` builds each sound from sine tones with soft attacks, a light room tail made from noise and a
15 ms fade, then sets it to -12 dB RMS over the loud part, a little less where the peak ceiling comes first (Tick, by
0.4 dB), with peaks at most -1 dBFS; 48 kHz mono 16-bit. The six sets made from scratch drew their noise from one
generator seeded with 7. The script starts each set's noise from the state that generator had reached for it, so the
shipped files are byte for byte the ones picked by ear, come out the same on every run, and one set never depends on
another. `python3 tools/make-sounds.py --check` makes them in memory and fails if a committed sample differs by more
than 2 steps.

## When a sound plays

`Session.reduce` stays pure. It says when a sound is due, as `Effect.Sound(START)` or `Effect.Sound(STOP)`, and
`SoundPlayer` decides whether to play it and how loud.

| Moment | Sound |
|---|---|
| The microphone is ready (`FirstBuffer`), for a hold and for a tap that locks the take on | start |
| The recording has closed (`TailDone`) after a hold's release, a tap that stops a locked take, the 15-minute limit, 2 minutes without speech in a locked take, a touch the system took during a hold, or the bubble's service going | stop, whatever the take's outcome, a take with no speech too |
| A cancel; a call or another app taking the audio (`CALL`); the system stopping the microphone service (`FOREGROUND_STOPPED`); a microphone failure (`CaptureFailed`) | no stop sound, also when it comes during the stop tail of a stop that owed one |
| A take dropped before the microphone was ready | no sound at all |

A microphone silenced from its first read (another app recording) fails the take as `MIC_SILENCED` before it is ready:
no haptic tick and no start sound.

**Why the stop sound waits for the microphone to close.** The recorder closes the microphone before it reports the
take's end, and `TailDone` comes within about 350 ms of the stop tap, the stop tail's cap. A stop sound played at the tap
would be recorded in the stop tail. It would also keep the tail open to its cap when you stop in mid-sentence, because
the tail ends once sound has stopped. Played at `TailDone`, it can't land in the take. The haptic still ticks at the tap.
A stop sound that was owed is taken back when the tail is interrupted (`Stopping` with `CaptureFailed`, or with
`StopRequested` for `CALL` or `FOREGROUND_STOPPED`). The take keeps its audio focus until the tail ends, so a call that
takes the focus during the tail reaches it as `CALL`.

**Why the start sound stays in the recording.** It plays when the first audio arrives, so the microphone is already open,
and a take keeps every sample it reads. The sound is not trimmed from the take and no echo cancelling is added. In the
measurement below, the text of the Android app's default model did not change when a start sound was mixed in, even 12 dB
louder than the voice, with either set. The other two models were not run.

## The player

`SoundPlayer` (`audio/`) is one small class on a `SoundPool`. It runs on the main thread, like the ports that call it.

- It plays on `USAGE_ASSISTANT` with `CONTENT_TYPE_SONIFICATION`, so the phone's media volume applies. The volume
  setting scales that by `volume / 100`, the same in both ears. It reads Settings at every sound, so a new volume or set
  applies from the next sound.
- Do Not Disturb's priority mode lets the sounds play, and total silence mutes them. The usage decides this: Android
  counts `USAGE_ASSISTANCE_SONIFICATION` as a system sound, which the priority mode mutes by default (on a Pixel 10 on
  2026-12-01, a build that played the sounds on that usage was silent in that mode), and `USAGE_ASSISTANT` as media,
  which it lets play by default. With the speech content type, Android's audio policy can give the assistant usage a
  volume of its own; with sonification it plays at the media volume.
- It plays nothing unless the ringer mode and the audio mode are both normal. Silent and vibrate keep it quiet, and so
  do a call, a voice chat and a ringing phone. Media plays in silent and vibrate mode, so the ringer check is what
  keeps the sounds quiet there. Play the sounds follows the same rules and ignores the switch.
- `prepare` loads the chosen pair at start-up with the sounds on, and when Settings turns them on or picks a set, so a
  take's sound finds its file ready. With the sounds off nothing loads. If a decode failed, the next sound asks for the
  file again and waits for it.
- A cue that comes late never plays. At most one sound waits for its file, the newest. It is dropped once another sound
  played after it was asked for, or when it would play more than 300 ms (`PENDING_MAX_MS`) after it was asked for, and
  its rules are checked again when it would play.
- A take hushes the player before its microphone opens: a preview's stop still to come, a sound waiting for its file
  and the last stream all go, so a preview or the last stop sound does not play into the new take. A new sound also
  stops the one still playing.
- Play the sounds plays the start sound, then the stop sound 700 ms after the start sound played, with the set and volume
  the screen shows (they may not be saved yet). A second preview, or a take's sound, cancels the stop of the first. It
  does nothing while a take is live, and turning the switch off stops what still plays.
- Nothing throws out of it, because a sound must never take down a take. A failed load or play drops that one sound and
  is logged by its status or its exception's class, never by text. A load or a play that returns 0 counts as a failure.
  A sound the rules keep quiet logs a code too: `sound_quiet` with the ringer and audio modes as numbers, `sound_late`
  or `sound_overtaken`.

`Settings.soundCues` keeps three keys: `sounds_on` (off), `sounds_volume` (50) and `sounds_set` (a `SoundSet` name,
Drop). A volume outside 10 to 100 reads as the nearest bound, so a stored 0 never leaves the sounds on but silent. A set
this build doesn't know reads as Drop (Marimba and Pop from an earlier build, or one a later build adds), and a value of
another type reads as that key's default.

## Choices made on judgment

- **50 percent to start.** The files peak between -4.1 and -1.0 dBFS, so at 100 percent they play near full scale at the
  phone's media volume. 50 percent is a gain of 0.5, which is 6 dB lower. It is a judgment, not a measurement.
  The volume stops at 10 because the switch already turns the sounds off.
- **Quiet in silent, vibrate and calls.** A phone in silent or vibrate mode has asked for no sound, and no sound should
  cut into a call. The preview obeys the same rules.
- **Heard in Do Not Disturb's priority mode.** The sounds answer your own tap, and Do Not Disturb holds back
  interruptions from others, so they play in its priority mode, as media does by default. A priority mode set to block
  media mutes them too, and total silence always does.
- **Rows hidden while the switch is off.** The volume, the set and Play the sounds would change nothing then.
- **No stop sound for a cancel, a call, the system stopping the service or a microphone failure.** A sound during a call,
  or after another app took the audio, would be a failure, and a sound for a cancelled or failed take is a non-goal.

Accepted as it is:

- A drag that the gesture classifier decides after the microphone is ready discards the take after its start sound, with
  no stop sound. The tick haptic does the same. It should be rare, since a drag usually starts before the microphone is
  ready, but how rare was not measured.
- The welcome's try plays the sounds as the bubble does, when the saved switch is on. The switch is off on a first run,
  so the try is silent then.

## Alternatives

| | How | Trade-off |
|---|---|---|
| Chosen | The machine emits `Effect.Sound` at the two moments; one small player checks Settings and plays | The timing rules live in pure, host-tested code, and the stop sound after the microphone closes follows from `TailDone` |
| B | Hang the sounds on the haptic calls | The smallest diff, but the stop haptic fires at the tap, so the sound would land in the take |
| C | Play from the bubble view on press | No mic-ready timing: a press says nothing about when the microphone can hear |

Not in this feature: custom sounds, an output device picker (the phone routes sound to the speaker, headphones or a
Bluetooth device itself), a tone while recording, sounds for typed, failed or cancelled takes, and any change to the
recording path.

## What was measured

[2026-12-01-start-sound-overlap.md](../benchmarks/2026-12-01-start-sound-overlap.md) mixes each sound into the 11 public
clips at 0, +6 and +12 dB against the voice and runs the engines on them. On the Android default engine, run without the
app's Silero speech check, Drop's and Tick's start sounds changed no clip at any level, and a sound alone gave no text.
In the stop conditions one word changed once: with Drop's stop sound 12 dB over the voice inside the stop tail, "matter"
was read as "manner" (13 errors in 317 scored words, against 12 without a sound). The app plays the stop sound after the
microphone has closed, so a take never holds it. Marimba and Pop, measured first, changed no clip on that engine in any
of their 12 conditions. The benchmark also reports the iPhone app's engines.

That is the whole claim: digital mixes of 11 public clips, on the default model only. It does not cover a phone's
speaker bleeding into its own microphone, the delay of an audio route, or the time from stop to text. So checks by hand
on a phone are a step before release, and they had not been run when this was written: speech at once over the start
sound, quiet speech, a take with a sound and no speech, quick repeated takes; the sounds heard in Do Not Disturb's
priority mode and quiet in its total silence; quiet with the media volume at 0, in silent mode, in vibrate mode and
during a call; Bluetooth routing and its delay; and TalkBack. Run them before a release, and again when the player, the
sound files or the speech engine change.

## Where it lives

- `core/session/`: `Effect.Sound` and `Stopping.stopSound` in `Session.kt`, `SoundKind` in `Vocabulary.kt`, `SoundCues`
  and `SoundSet` in `SoundCues.kt`.
- `data/Settings.kt`: `soundCues`.
- `audio/SoundPlayer.kt`, and `res/raw/sound_{drop,tick}_{start,stop}.wav`, written by `tools/make-sounds.py`.
  `.gitignore` ignores WAV files and has an exception for these four.
- `app/`: `DictationController` (`DictationPorts.sound`), `AndroidPorts` (plays through `AppGraph.sounds`, and hushes it
  before a take's microphone opens), `AppGraph` (builds the player and calls `prepare`).
- `ui/`: `SoundSettings.kt` (`SoundSection`), `SettingsScreen.kt`, and `MainActivity.kt`, which saves, prepares, previews
  and hushes. The words are in `res/values/strings_settings.xml`.
- Checks: `SessionReducerTest`, `SessionPropertyTest` (check 11), `SoundPlayerTest`, `SettingsTest`,
  `DictationControllerTest`, `AppGraphTest`, `AndroidPortsTest`, `RecorderTest` (the microphone is let go before the
  take's end is reported) and `LicensesTest` on the host; `SoundSettingsTest` on a device;
  `python3 tools/make-sounds.py --check` for the files.
