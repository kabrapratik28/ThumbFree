# Start and stop sounds against the speech engines, December 2026

Date: 2026-12-01. All numbers come from a Mac (Apple M4 Pro, 48 GB, macOS 27.2.1, Xcode 27.2), not from a phone. Build:
this repository at commit `d61d80243f19a0710c3f13c5fd857b27962e4c64` as it stood before the start and stop sounds
change, plus one throwaway test file for the iPhone engines. The change touches neither engine.

The Android app plays its start sound once the first audio has arrived, so the microphone is open and can hear part of
it. A stop sound played at the tap would land in the stop tail. Does either change what a speech engine writes? This
mixes the sounds into 11 public clips and counts the words that change. It ran twice on the same day with the same
method: first with Marimba and Pop, the sets first planned, then with Drop and Tick, the sets the app ships. The
decision it belongs to is in [start-and-stop-sounds.md](../decisions/start-and-stop-sounds.md).

## Result

Drop and Tick, the shipped sets:

- **Android default engine:** no start sound changed a clip, with either set, at any level. In the stop conditions one
  word changed once: with Drop's stop sound 12 dB over the voice, the last word of a 4.8 s clip, "matter", was read as
  "manner" (13 errors instead of 12). That condition puts the stop sound in the stop tail, which the app avoids by
  playing it after the microphone has closed.
- **iPhone English engine (Parakeet TDT v2):** the made-up name of the first round flips to another wrong spelling in 7
  of the 12 conditions. No word was added or lost, so the WER stayed 3.79%.
- **iPhone multilingual engine (Parakeet TDT v3):** the made-up names of one clip read differently in all 12
  conditions, a small word drops in 4, and one condition, Tick's start sound at +12 dB, loses 8 words at the end of an
  18.3 s clip: the same 8 words the first round lost with no sound at all, when that clip was turned down further.
- **A sound alone** gave no text on any engine, at any level.

Marimba and Pop, the first round:

- **Android default engine:** no clip changed in any of the 12 sound conditions. The word error rate (WER) was 3.79% in
  every one of them, as it is without a sound.
- **iPhone English engine:** one made-up name flips between two wrong spellings, "Roger" and "Rogado", in 8 of the 12
  conditions. No word was added or lost, so the WER stayed 3.79%. A 1 dB gain change and -70 dBFS noise do not flip it.
- **iPhone multilingual engine:** small changes of the size its own -70 dBFS noise control also shows, and one loss of
  8 words at the end of the 18.3 s clip. With no sound at all, the same clip turned down by the amount that mix turned
  it down loses the same 8 words. So that loss comes from the quieter voice, not from the sound.
- **A sound alone** gave no text on any engine, at any level.

What this shows: digital mixes of 11 public clips changed no words on Android's default engine with any start sound
(run without the app's Silero speech check), changed one word there with a stop sound 12 dB over the voice inside the
stop tail, and left the WER unchanged on the iPhone English engine. What it does not show: how a phone's speaker, the
room and the audio route change a sound before the microphone hears it, how late a wired or Bluetooth route plays it,
or the time from stop to text. None of those was measured.

## Method

**Clips.** The 11 public clips in [`testdata/public-bench/`](../../testdata/public-bench/): JFK and 10 LibriSpeech
utterances, with their reference texts in `refs.tsv` (317 scored words, see Scoring).
[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) credits them.

**Sounds.** A start and a stop sound for each set, converted to 16 kHz mono 16-bit with
`afconvert -f WAVE -d LEI16@16000 -c 1`.

- First round: Marimba and Pop, MIT-licensed files from another project, 0.53 to 0.79 s long. The app no longer ships
  them.
- Second round: Drop and Tick, the files the app ships, made by `tools/make-sounds.py` (Drop 0.35 and 0.36 s, Tick
  0.11 and 0.18 s).

**Conditions.** Every condition, the clean one too, starts from 300 ms of silence and then the clip, so a mixed clip
differs from the clean one only by the sound, apart from the whole-mix scaling below.

| Condition | What is mixed in |
|---|---|
| Start | The start sound, beginning 100 ms before the first speech frame (the first 30 ms frame within 35 dB of the loudest), so you talk over most of it |
| Stop | The first 350 ms of the stop sound, beginning where speech ends. That is all a stop tail could record if the sound played at the tap. The app plays it after the microphone has closed, so this is the case it avoids |
| Sound alone | 300 ms of silence, the start sound at JFK's speech level plus the offset, 1.2 s of silence: no speech |
| Control, 1 dB quieter | The clean clip, 1 dB quieter. No sound. First round only |
| Control, noise | The clean clip with white noise at -70 dBFS RMS (seed 7). No sound. First round only |
| Control, scaled like Pop at +12 dB | Each clean clip scaled by the factor its Pop start +12 dB mix was scaled by. No sound. First round, iPhone v3 only |

Start, stop and sound alone each run with both sets of a round at three levels: +0, +6 and +12 dB. The level is the
sound's RMS against the clip's speech RMS, each taken over the 30 ms frames within 25 dB of its loudest frame. At +12 dB
the sound's amplitude is about four times the voice's. A mix that would pass full scale is scaled down as a whole to a
0.99 peak, which turns the voice down too. The largest cuts at +0, +6 and +12 dB were 3.0, 9.0 and 15.0 dB with Pop;
none, 2.8 and 8.8 dB with Marimba; none, 3.0 and 9.0 dB with Drop; and none, 5.9 and 11.9 dB with Tick, whose sharp
peaks scale a mix down the most.

**Engines and builds.** Both rounds ran the same engines, builds and harness.

| Name in the tables | Engine | How it ran |
|---|---|---|
| Android | Parakeet Unified EN 0.6B, 8-bit (Q8_0), the app's default model, at Hugging Face revision `7e948f21b7bdbac698d3318db9d350f1096f3b6c`, on transcribe.cpp `7d37cea` plus the series in `third_party/patches/`, built as a macOS library from `tools/v3-check/CMakeLists.txt` | The worker of `tools/v3-check.py`: the app's run parameters, 4 threads and the persistent thread pool as the app runs them, each clip padded as `Padding.forEngine` pads it, one call per clip, without the app's Silero speech check |
| iPhone v2 | Parakeet TDT 0.6B v2 (English) on Core ML, the files `ios/docs/models/model-manifest.json` pins (conversion revision `ee09c569f73759e6d44c9bd16766f477b2b36d39`) | `ChunkedTranscriber` of `TFEngine` with the Silero speech check (Core ML, v6.2.1, revision `b419383c55c110e2c9271fa6ee0ea83d03c70d96`), built in release mode and run by `swift test -c release` on the Mac. The clip goes in as 20 ms blocks, the stop comes at its end, and blocks of silence follow as the stop tail until it ends (1 s at most), as `tfreplay` does |
| iPhone v3 | Parakeet TDT 0.6B v3 (multilingual) on Core ML, pinned the same way (revision `7dd20fe6b1797d35f5e3307e8b1732d9a178edfe`) | The same |

**Runs.** One run per condition and engine. First round: 171 runs per engine (15 conditions of 11 clips and 6
sound-alone clips), and 11 more for the scaled control. Second round: 149 runs per engine (13 conditions of 11 clips and
6 sound-alone clips). The engines were assumed deterministic for a given input, not checked, so each condition ran once.
The first round's two no-sound controls show how much a tiny change to the input moves each engine.

**Scoring.** WER is the word errors (edit distance over lowercase ASCII words, "Mr" read as "mister") summed over the
11 clips and divided by the 317 scored words, so one word is 0.32 points. An apostrophe splits a word, so "Quilter's"
counts as two; `refs.tsv` has 312 words by whitespace. Clips changed counts the clips whose words differ from the same
engine's clean run.

## Results

Each cell is the WER, then the number of clips changed out of 11.

### Drop and Tick, the shipped sets

| Condition | Android | iPhone v2 | iPhone v3 |
|---|---|---|---|
| Clean | 3.79%, 0 | 3.79%, 0 | 4.10%, 0 |
| Start, Drop, +0 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 1 |
| Start, Drop, +6 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 1 |
| Start, Drop, +12 dB | 3.79%, 0 | 3.79%, 1 | 3.79%, 2 |
| Start, Tick, +0 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 1 |
| Start, Tick, +6 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 1 |
| Start, Tick, +12 dB | 3.79%, 0 | 3.79%, 1 | 5.99%, 3 |
| Stop, Drop, +0 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 1 |
| Stop, Drop, +6 dB | 3.79%, 0 | 3.79%, 0 | 4.10%, 1 |
| Stop, Drop, +12 dB | 4.10%, 1 | 3.79%, 0 | 3.79%, 2 |
| Stop, Tick, +0 dB | 3.79%, 0 | 3.79%, 0 | 4.10%, 1 |
| Stop, Tick, +6 dB | 3.79%, 0 | 3.79%, 0 | 4.10%, 1 |
| Stop, Tick, +12 dB | 3.79%, 0 | 3.79%, 0 | 3.79%, 2 |
| Sound alone, both sets, all three levels (6 conditions) | no text | no text | no text |

The Android WER is 12 errors in 317 scored words in every row but Stop, Drop, +12 dB, which has 13. iPhone v2 is 12 in
every row. iPhone v3 is 13 clean and 12 or 13 everywhere else except Start, Tick, +12 dB, which has 19.

**Android.** One clip changes in one condition: `1272-128104-0001` (4.8 s), with Drop's stop sound at +12 dB, reads its
last word "matter" as "manner", a word said earlier in the same sentence. The stop sound begins where speech ends, at
the end of that word, 12 dB over the voice. No other condition changed a clip.

**iPhone v2.** One clip changes: `1272-135031-0023` (7.5 s), which has the made-up name Ruggedo and reads "Roger" clean.
With a sound it reads "Rogado" in 6 conditions (Drop's start sound at +0 and +6 dB, Tick's at all three levels, and
Drop's stop sound at +0 dB) and "Reggie" with Drop's start sound at +12 dB. All are wrong spellings, so the word is wrong
either way and the WER does not move.

**iPhone v3.** Three clips change.

- `1272-135031-0023` (7.5 s) reads its made-up names differently in all 12 conditions: "Galico" becomes "Calico" in 9;
  with Tick's start sound "Virgado" becomes "Virgo" at all three levels, and "Galico" becomes "Galapag" at +6 and +12 dB.
- `1272-128104-0004` (29.4 s) drops the word "to" in the 4 conditions at +12 dB. The first round's noise control, with no
  sound, dropped the same word.
- `1272-128104-0009` (18.3 s) loses its last 8 words, "days of art Michelangelo was the furnishing upholsterer", with
  Tick's start sound at +12 dB. That loss is why the WER of that condition is 5.99% (19 errors, against 13 clean). The
  first round's scaled control lost the same 8 words with no sound at all, with this clip turned down 7.6 dB; the Tick
  mix turned it down 4.9 dB. No control at that level was run, so this round does not show whether the quieter voice
  alone explains the loss.

### Marimba and Pop, the first round

| Condition | Android | iPhone v2 | iPhone v3 |
|---|---|---|---|
| Clean | 3.79%, 0 | 3.79%, 0 | 4.10%, 0 |
| Control, 1 dB quieter | 3.79%, 0 | 3.79%, 0 | 4.10%, 0 |
| Control, noise at -70 dBFS | 3.79%, 0 | 3.79%, 0 | 4.42%, 1 |
| Start, Marimba, +0 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 0 |
| Start, Marimba, +6 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 0 |
| Start, Marimba, +12 dB | 3.79%, 0 | 3.79%, 1 | 3.79%, 1 |
| Start, Pop, +0 dB | 3.79%, 0 | 3.79%, 0 | 4.10%, 1 |
| Start, Pop, +6 dB | 3.79%, 0 | 3.79%, 0 | 3.79%, 2 |
| Start, Pop, +12 dB | 3.79%, 0 | 3.79%, 1 | 5.99%, 3 |
| Stop, Marimba, +0 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 1 |
| Stop, Marimba, +6 dB | 3.79%, 0 | 3.79%, 1 | 4.10%, 1 |
| Stop, Marimba, +12 dB | 3.79%, 0 | 3.79%, 1 | 3.79%, 2 |
| Stop, Pop, +0 dB | 3.79%, 0 | 3.79%, 0 | 4.10%, 0 |
| Stop, Pop, +6 dB | 3.79%, 0 | 3.79%, 0 | 3.79%, 2 |
| Stop, Pop, +12 dB | 3.79%, 0 | 3.79%, 1 | 3.79%, 1 |
| Sound alone, both sets, all three levels (6 conditions) | no text | no text | no text |
| Control, scaled like Pop at +12 dB | not run | not run | 5.99%, 3 |

The Android WER is 12 errors in 317 scored words in every row. iPhone v2 is also 12 in every row. iPhone v3 is 13 clean
and between 12 and 14 everywhere except Start, Pop, +12 dB and the scaled control, which have 19.

**Android.** Nothing changed in any condition, including the Pop +12 dB ones, where the voice was turned down by up to
15 dB.

**iPhone v2.** One clip changes: `1272-135031-0023` (7.5 s), which has the made-up name Ruggedo. Clean, it reads
"Roger". With a sound it reads "Rogado" in 8 of the 12 conditions: all six Marimba ones and both Pop ones at +12 dB. Both
are wrong spellings, so the word is wrong either way and the WER does not move. Neither control moves it, so the sound
nudges that one uncertain word.

**iPhone v3.** Three clips change, and the engine also moves on its own noise control (the -70 dBFS noise, with no sound,
drops the word "to" and reads "up guards" as "upguards" on the 29.4 s clip).

- `1272-128104-0004` (29.4 s) drops the word "to" in 6 of the 12 conditions, and in one of them reads "atom" for "adam".
- `1272-135031-0023` (7.5 s) reads the made-up names differently in 7 of the 12: "Galico" becomes "Calico" in 5, and in
  2 it becomes "Galapag" with "Virgado" read as "Virgo".
- `1272-128104-0009` (18.3 s) loses its last 8 words, "days of art Michelangelo was the furnishing upholsterer", in one
  condition: Start, Pop, +12 dB. That loss is why the WER of that condition is 5.99% (19 errors, against 13 clean).

The scaled control has no sound. Its clips are the clean ones turned down by the factors the Pop +12 dB start mix used,
6.3 to 14.6 dB, and 7.6 dB for `1272-128104-0009`. Its text loses the same 8 words from that clip and reads "Calico"
for "Galico". On the 29.4 s clip it drops the same "to" and also reads "atom" for "adam". Its WER and its three changed
clips equal the Start, Pop, +12 dB row. So the loss comes from the quieter voice. It is an existing behavior of the
multilingual engine path, found here by accident and not studied.

## What it can't show

- A digital mix is not a phone. A real sound leaves a speaker, crosses a room, reaches the microphone later and quieter,
  and may be changed by the phone's audio processing. The three levels are generous steps, not levels measured on a phone.
- The Android engine ran alone, one call per clip, with no speech check. The app's Silero check runs beside the engine
  on each chunk and drops the text of a chunk it hears no speech in. It never changes the audio the engine hears, so it
  can withhold a chunk's words but never add one. It was not run here. The app's cutting of long takes into chunks was
  not exercised either: each clip went to the engine in one call, while the app's `ChunkPlanner` can cut a take from
  10 s on.
- Only the Android app's default model ran. Its other two models, the multilingual Parakeet TDT 0.6B v3 and Canary 180M
  Flash (both Q8_0 on transcribe.cpp), were not run, so this shows nothing about them. The iPhone v3 rows run a Core ML
  conversion of the multilingual model, a different build, and do not stand in for the Android one.
- Both engines ran on a Mac. The Android engine's Mac build has no CPU repack buffer, so patch 0002 does not act there
  and its kernels differ from a phone's. The iPhone engines ran Core ML on the Mac's chip, not an iPhone's. Each row
  compares conditions on the same engine and machine, but a phone's text can differ in details.
- 11 clips and 317 scored words are a small sample: 10 clean LibriSpeech readings and one old speech recording. No
  change on Android with a start sound is not proof that none ever happens.
- Each condition ran once, and the second round ran no controls of its own.
- The clean WER here, 3.79% (12 errors), is one word more than the 3.47% (11 errors) that
  [the speed benchmark](2026-09-26-speed.md) and the README give for the same clips. That figure was measured earlier, on an
  earlier engine build. The one-word gap is not studied here, and this benchmark changes no figure there.
- The harness is not part of the repository: a mixer and a scorer in Python and one throwaway Swift Testing file for the
  iPhone engines. The method above is meant to be enough to redo it, and the Android engine runs through
  `tools/v3-check.py`.
