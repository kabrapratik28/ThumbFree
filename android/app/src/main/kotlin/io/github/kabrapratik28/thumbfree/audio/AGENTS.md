# audio: capture, the microphone service, audio focus and the sounds

`Recorder` runs a take: it opens the WAV, then the microphone (`AudioRecordSource`), reads 20 ms blocks at 16 kHz mono
16-bit, feeds the speech gate and the chunk planner (`core/audio`), and writes every sample to
`filesDir/recordings/<session>.wav`. `RecordingService` is the microphone foreground service each take needs,
`AudioFocus` pauses other media while the user speaks, `PcmRing` hands samples between threads, and `SoundPlayer` plays
the start and stop sounds.

## Invariants

- The WAV keeps every sample read. The gate and the planner only judge frames, and the engine's padding for short clips
  (`core/audio/Padding.kt`) never reaches the file. The only samples added are the zeros that fill an early stop tail.
- The microphone opens only after the foreground service has started (`ForegroundListener.onForegroundStarted`). A
  background app without that service records silence, and Android 14 and newer may refuse to start it.
- A take refuses to start with less than 64 MiB free (`WavWriter.MIN_FREE_BYTES`). The WAV is synced at chunk
  boundaries and at the end, not on every write.
- Reads never block: a read with nothing ready waits 10 ms and returns 0, so the capture loop can check its stall rule,
  the stop tail and cancel between reads. Every microphone failure becomes a `CaptureException` with its `Code`.
- A mic silenced from its first read (another app's capture) fails the take as `MIC_SILENCED` before `onFirstBuffer`,
  so no haptic tick and no start sound announce a mic that hears nothing.
- The stop tail ends when the user had already paused, when sound has stopped for `HANGOVER_MS`, or at the 350 ms cap.
  A tail that ends early is filled with zeros to the length the cap would have recorded, so the engine hears the
  same length as before; the microphone still closes early.
- `Recorder` lets go of the microphone before it calls `onStopped`, so the stop sound, played at `TailDone`, can't be
  recorded (`RecorderTest` checks it on every take).
- Audio focus is transient and exclusive for the take, until its stop tail ends. It never changes a volume or mutes
  the microphone. A loss to another app (a call) stops the take with no stop sound, and in the tail takes back the one
  owed; a request to duck does not.
- `SoundPlayer` plays on the assistant usage at the media volume, so Do Not Disturb's priority mode lets it play and
  total silence mutes it. It stays quiet unless the ringer mode and the audio mode are both normal: silent, vibrate, a
  call, a voice chat and a ringing phone keep every sound quiet, the preview too. It is main thread only, and nothing
  throws out of it: a sound must never take down a take.
- A late or overtaken cue never plays. One sound waits for its file at most, the newest. It is dropped once another
  sound played after it was asked for, or when it would play more than `PENDING_MAX_MS` (300 ms) after it was asked
  for, and its rules are checked again when it would play. A new sound stops the one still playing. `prepare` loads
  the chosen pair at start-up and when Settings turns the sounds on or picks a set, so a take's sound finds it ready.
- A take calls `SoundPlayer.hush` before its mic opens (a preview's stop, the waiting sound and the last stream all
  go), so a preview or the last take's stop sound does not play into it. The switch turning off calls it too, and Play
  the sounds does nothing while a take is live.
- The four files in `res/raw/` are ThumbFree's own sounds, made by `tools/make-sounds.py`. Change the script, never
  the files, and write them with it; `python3 tools/make-sounds.py --check` fails when the two are out of step.
- `PcmRing` has exactly one writer thread and one reader thread. It needs no lock; adding a second writer breaks it.

## Testing

- Host: `RecorderTest` (with `FakeAudioSource`), `RecordingServiceTest`, `AudioFocusTest`, `PcmRingTest`,
  `AudioRecordSourcePermissionTest`, `SoundPlayerTest` (Robolectric's `ShadowSoundPool`), and the gate and planner tests
  in `core/audio`.
- Device: `AudioRecordSourceTest` for the real microphone. `android/tools/fgs-gate.sh <serial>` checks that a tap on the
  bubble over another app starts the service and captures real audio while none of our activities is visible.

## Pitfalls

- A blocking `AudioRecord.read` on a stalled device may never return; keep reads non-blocking.
- After `DEVICE_LOST`, `start()` builds a new `AudioRecord`; don't reuse the old one.
- The phone's own screen recorder with audio competes for the microphone, and the take then stops with its
  microphone-taken code. Record demos with the computer's microphone instead.
- `SoundPool` decodes on its own thread. In a test, end each load with `shadowOf(pool).notifyResourceLoaded(res, true)`
  before the next sound: only the newest sound waits for its file.
