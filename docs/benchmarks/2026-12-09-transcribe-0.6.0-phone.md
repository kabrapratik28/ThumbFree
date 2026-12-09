# Speech engine 0.6.0 against 0.2.4 on a Pixel 10, December 2026

The Android app's speech engine, transcribe.cpp, moved from 0.2.4 to v0.6.0 with ThumbFree's patch series rebased
([the decision record](../decisions/native-build.md#rebase-onto-transcribecpp-v060)).
[The emulator benchmark](2026-12-08-engine-0.6.0.md) compared the two engines without a phone. This page compares them
on a Pixel 10 in one run, on the night of 9 to 10 December 2026, with the two engines taking turns command by command.

In short:
- **Speed.** Through the app's path into its speech engine, both Parakeet models run as fast on 0.6.0 as on 0.2.4. The
  medians differ by 6% less to 11% more (30 ms less to 46 ms more), in both directions, by about as much as one round
  differs from the next. Canary 180M Flash is 8 to 9% slower on the 11 s and 29.4 s clips, in every round.
- **Memory.** The same, except v3's peak with the 29.4 s clip: 1,015,872 kB in :engine, 57 MB above 0.2.4's.
- **Accuracy.** The 11 public clips give Unified the same words (3.47% WER). v3 and Canary each change one word: v3
  goes from 3.79% to 3.47%, Canary from 3.47% to 3.79%.

## Setup

- **Device.** A Pixel 10 (Tensor G5: one Cortex-X4 at 3.78 GHz, five Cortex-A725 at 3.05 GHz, two Cortex-A520 at
  2.25 GHz), Android 17. It sat on a cool surface out of its case, plugged in over USB at 80%, its screen on,
  unlocked and dimmed. ggml loaded its `armv8.6_1` CPU module with both engines. The test process could use CPUs 0
  to 6, so not the X4.
- **Builds.** Debug APKs (`-O3`, asserts on), installed as a bench copy (`.bench`), the only ThumbFree on the phone:
  - 0.2.4: this repository at `122c2e01`, with transcribe.cpp `7d37cea` (v0.2.4) and patches 0001 to 0015.
  - 0.6.0: the same app at `d15527ae`, with transcribe.cpp `fcdf11c` (v0.6.0) and the rebased patches 0001 to 0015.
  - Both test APKs carry `EngineBenchTest` as `761ee52e` has it (each load's time and :engine's memory per call). The
    tool checked with dexdump that the two hold the same `EngineBenchTest` classes.
- **Models.** 8-bit (Q8_0) GGUFs, each checked on the phone against the catalog's SHA-256: Parakeet Unified EN 0.6B
  (`4b50b6dd…f38795`), Parakeet TDT 0.6B v3 (`5859f779…802cc7`) and Canary 180M Flash (`e13c7f5d…e297c`).
- **Configurations.** Unified with the hint "en", v3 with none (as the app runs it), Canary with "en", each on both
  engines.
- **Tool.** `android/tools/engine-bench-phone.sh` at `761ee52e`, with one APK folder per engine. It ran 3 rounds, each
  with the six configurations in turn, the engines alternating (0.2.4, 0.6.0, 0.2.4, ...); the second round ran in
  reverse order. Each round ran, for each configuration:
  - `EngineBenchTest#speed`: the engine called directly in the test process with 4 threads, without the app's
    persistent pool, fast-core pinning or performance hints. One warm-up, then 10 runs on each speed clip.
  - `EngineBenchTest#remote`: the app's own path, RemoteEngine into the bench copy's :engine, with Silero's speech
    check alongside, the persistent pool, fast-core pinning and ADPF hints. It asks for 6 threads, as the app's queue
    does. One warm-up, then 5 calls per clip, 2 s apart.

  Then `EngineBenchTest#accuracy` ran once per configuration on the 11 public clips. Between commands of the two
  engines, `adb install -r` put the other engine's APKs in place; the models and clips stayed.
- **Clips.** Public only. Speed used LibriSpeech `1272-141231-0017` (3.7 s), JFK (11.0 s) and LibriSpeech
  `1272-128104-0004` (29.4 s). WER used the 11 clips of `testdata/public-bench` (317 words).
- **Thermal handling.** Every timed command started at thermal status 0; status 1 begins at a skin temperature of
  39 °C on this phone. The tool waits up to 900 s for status 0 before each timed command; in this run it never had to.
- **Screen.** The tool pressed Scroll Lock twice every 15 s. In the first 8 minutes, a loop on the Mac also pressed it
  twice about every 9 s. Together they kept the screen on, and before every command the tool checked that the screen
  was on and unlocked.
- **Summed up.** Medians and 90th percentiles (nearest rank). The app's path has 15 calls per clip and configuration;
  the engine alone has 30 runs. The real-time factor (RTF) is the call's wall time over the audio's length on the app's
  path. For the engine alone it is mel plus encoder plus decoder time over that length. PSS is the median over the
  runs; peak RSS is the highest VmHWM. MB are 1,024 kB.

## Speed through the app's path

The app's call into its speech engine for a whole clip:

| Model | Clip | 0.2.4 wall ms, median (90th) | 0.6.0 wall ms, median (90th) | Change | RTF 0.2.4, median / 90th | RTF 0.6.0, median / 90th |
|---|---|---|---|---|---|---|
| Unified, "en" | 3.7 s | 226 (249) | 251 (268) | +11% | 0.061 / 0.067 | 0.067 / 0.072 |
| Unified, "en" | 11.0 s (JFK) | 543 (602) | 567 (586) | +4% | 0.049 / 0.055 | 0.052 / 0.053 |
| Unified, "en" | 29.4 s | 1,494 (1,563) | 1,540 (1,759) | +3% | 0.051 / 0.053 | 0.052 / 0.060 |
| v3 | 3.7 s | 251 (309) | 237 (253) | -6% | 0.067 / 0.083 | 0.063 / 0.068 |
| v3 | 11.0 s (JFK) | 524 (582) | 557 (605) | +6% | 0.048 / 0.053 | 0.051 / 0.055 |
| v3 | 29.4 s | 1,539 (1,560) | 1,509 (1,546) | -2% | 0.052 / 0.053 | 0.051 / 0.053 |
| Canary, "en" | 3.7 s | 1,123 (1,242) | 1,119 (1,290) | 0% | 0.301 / 0.333 | 0.300 / 0.345 |
| Canary, "en" | 11.0 s (JFK) | 1,701 (1,979) | 1,835 (2,028) | +8% | 0.155 / 0.180 | 0.167 / 0.184 |
| Canary, "en" | 29.4 s | 5,298 (6,162) | 5,781 (6,056) | +9% | 0.180 / 0.210 | 0.197 / 0.206 |

Each round's median, wall ms:

| Model | Clip | 0.2.4, rounds 1 / 2 / 3 | 0.6.0, rounds 1 / 2 / 3 |
|---|---|---|---|
| Unified, "en" | 3.7 s | 240 / 223 / 228 | 266 / 223 / 253 |
| Unified, "en" | 11.0 s (JFK) | 533 / 543 / 591 | 568 / 520 / 567 |
| Unified, "en" | 29.4 s | 1,484 / 1,518 / 1,466 | 1,542 / 1,485 / 1,628 |
| v3 | 3.7 s | 251 / 245 / 267 | 232 / 236 / 243 |
| v3 | 11.0 s (JFK) | 526 / 520 / 550 | 552 / 557 / 572 |
| v3 | 29.4 s | 1,546 / 1,539 / 1,513 | 1,435 / 1,543 / 1,509 |
| Canary, "en" | 3.7 s | 999 / 1,141 / 1,202 | 1,096 / 1,207 / 1,105 |
| Canary, "en" | 11.0 s (JFK) | 1,618 / 1,701 / 1,702 | 1,778 / 1,875 / 1,778 |
| Canary, "en" | 29.4 s | 5,347 / 5,277 / 5,374 | 5,832 / 5,875 / 5,661 |

For the two Parakeet models the differences go both ways: v3 is faster on 0.6.0 for the 3.7 s clip and slower for
JFK in every round, and Unified's rounds overlap on every clip. Canary is slower on the two longer clips in every round,
by 134 and 483 ms at the median.

Unified's 0.2.4 figures match September's within 4%: 227, 546 and 1,446 ms then
([the September benchmark](2026-09-26-speed.md#multilingual-model)). v3's 3.7 s clip took 13% longer than its 222 ms
then, and its other two clips are within 8%. Canary takes longer through the app's path than alone on both engines;
the app's persistent pool runs Parakeet's graphs, not Canary's (patch 0011).

## The engine alone

In the test process, 4 threads, without the pool. Medians, and the real-time factor's median and 90th percentile:

| Model | Clip | Encoder ms, 0.2.4 / 0.6.0 | Decoder ms, 0.2.4 / 0.6.0 | Mel ms, 0.2.4 / 0.6.0 | RTF 0.2.4, median / 90th | RTF 0.6.0, median / 90th | Change |
|---|---|---|---|---|---|---|---|
| Unified, "en" | 3.7 s | 297 / 327 | 34 / 29 | 6.1 / 6.1 | 0.091 / 0.121 | 0.096 / 0.122 | +6% |
| Unified, "en" | 11.0 s (JFK) | 641 / 716 | 48 / 50 | 11.2 / 11.0 | 0.063 / 0.080 | 0.071 / 0.081 | +11% |
| Unified, "en" | 29.4 s | 1,854 / 2,038 | 129 / 129 | 32.9 / 33.0 | 0.068 / 0.084 | 0.075 / 0.087 | +10% |
| v3 | 3.7 s | 310 / 294 | 39 / 34 | 6.4 / 6.1 | 0.098 / 0.108 | 0.090 / 0.118 | -9% |
| v3 | 11.0 s (JFK) | 724 / 630 | 62 / 55 | 11.8 / 10.8 | 0.073 / 0.078 | 0.063 / 0.077 | -13% |
| v3 | 29.4 s | 2,006 / 1,858 | 167 / 158 | 33.1 / 29.9 | 0.076 / 0.081 | 0.071 / 0.079 | -7% |
| Canary, "en" | 3.7 s | 243 / 241 | 359 / 340 | 6.7 / 6.8 | 0.164 / 0.214 | 0.156 / 0.194 | -5% |
| Canary, "en" | 11.0 s (JFK) | 470 / 481 | 512 / 513 | 11.6 / 12.1 | 0.091 / 0.101 | 0.091 / 0.103 | 0% |
| Canary, "en" | 29.4 s | 1,170 / 1,202 | 2,035 / 2,308 | 26.7 / 28.8 | 0.113 / 0.118 | 0.121 / 0.128 | +7% |

The engine alone slowed as the phone warmed, since its threads are not pinned. Its commands started at skin
temperatures from 30.6 °C (round 1's first) to 38.7 °C, all at status 0. In rounds 2 and 3 its runs took up to 46%
longer than in round 1, by different amounts from command to command. That is why the medians above move in opposite
directions for Unified and v3, which share an encoder shape. The app's path, pinned to fast cores, varied far less.

In round 1, the coolest, the two engines are within 4% for both Parakeet models:
- Unified: RTF 0.087, 0.061 and 0.057 on 0.2.4 against 0.087, 0.061 and 0.058 on 0.6.0.
- v3: 0.085, 0.062 and 0.057 against 0.087, 0.062 and 0.056.

Canary's decoder is the exception. On the 29.4 s clip it took longer on 0.6.0 in every round, 2,308 against 2,035 ms
at the median (13%), which matches its slower calls through the app's path.

## Memory

| Model | :engine PSS, 0.2.4 / 0.6.0 | :engine peak RSS, 0.2.4 / 0.6.0 | Test process PSS, 0.2.4 / 0.6.0 | Test process peak RSS, 0.2.4 / 0.6.0 |
|---|---|---|---|---|
| Unified, "en" | 682 / 690 MB | 950,812 / 954,356 kB | 714 / 721 MB | 1,007,260 / 1,005,256 kB |
| v3 | 691 / 695 MB | 958,000 / 1,015,872 kB | 722 / 726 MB | 1,016,620 / 1,070,360 kB |
| Canary, "en" | 323 / 317 MB | 863,456 / 855,496 kB | 347 / 341 MB | 905,388 / 897,072 kB |

:engine runs the model the way the app does, with Silero loaded beside it. Its figures are read after each call, 45
per configuration. The test process also holds the test runner. PSS differs by 8 MB at most.

v3's peak is 57 MB higher on 0.6.0 in :engine and 52 MB higher in the test process, and it comes from the 29.4 s clip.
In the test process, which runs the clips from shortest to longest, 0.6.0's peak is 976 MB through the two shorter
clips and rises to 1,045 MB with the 29.4 s clip, while 0.2.4 stays at 993 MB. The highest figure, 1,070,360 kB, is
under NativeEngineTest's bound of 1.2 GB. Canary's peak is 8 MB lower on 0.6.0.

Model load, ms, in each round. Every load is in a fresh process; the load through :engine also starts that process,
Silero and the thread profile:

| Model | Engine | In the test process | Through :engine |
|---|---|---|---|
| Unified, "en" | 0.2.4 | 1,124 / 1,325 / 977 | 1,679 / 1,255 / 1,359 |
| Unified, "en" | 0.6.0 | 925 / 1,239 / 1,012 | 1,647 / 1,474 / 1,470 |
| v3 | 0.2.4 | 935 / 1,202 / 1,912 | 1,771 / 1,715 / 2,492 |
| v3 | 0.6.0 | 912 / 909 / 1,226 | 1,584 / 2,755 / 2,422 |
| Canary, "en" | 0.2.4 | 467 / 197 / 301 | 850 / 635 / 856 |
| Canary, "en" | 0.6.0 | 49 / 58 / 59 | 457 / 1,093 / 634 |

v0.6.0 memory-maps the weights the patch series leaves alone, which is all of Canary's, so Canary's load in the test
process falls from 197 to 467 ms to 49 to 59 ms. Parakeet's loads vary as much between rounds as between engines.

## Accuracy

The 11 public clips, one pass each, scored as `engine-bench.py` scores them (lowercase letters and digits, so
punctuation does not count):

| | Unified, "en" | v3 | Canary, "en" |
|---|---|---|---|
| WER, 0.2.4 | 3.47% (11 errors) | 3.79% (12 errors) | 3.47% (11 errors) |
| WER, 0.6.0 | 3.47% (11 errors) | 3.47% (11 errors) | 3.79% (12 errors) |
| JFK exact | yes, both | yes, both | yes, both |
| Texts that change | 3 of 11, punctuation only | 2 of 11 | 1 of 11 |

For Unified, as on the emulator, three clips differ only in a final period: two lose it and one gains it. The decision
record traces this to upstream, most likely its dropped padding frame.

v3 writes "and" for "an" on `1272-128104-0004` (one error fewer) and "galico" for "calico" on `1272-135031-0023`
(two errors either way). Canary writes "an" for "and" on `1272-128104-0004` (one error more). A pass at 00:04 the
same night, before this run, gave the same texts byte for byte for all six configurations.

## Conditions

The measurement took 41 minutes, 01:42 to 02:24 on 10 December. The battery stayed at 80%, plugged in, and warmed from
29.8 °C to 37.8 °C. The skin temperature (the thermal HAL's VIRTUAL-SKIN) went from 30.6 °C to 38.5 °C, and read at
most 38.7 °C as a command started. Every run and call stayed at thermal status 0, and all 3 rounds ran.

## What this can't show

- Stop to text in the app. The app transcribes a long take in pieces while you speak, so only its last piece is left
  when you stop. These calls transcribe each clip whole. The README's stop-to-text figures were measured on 0.2.4.
- A release build. This is a debug build with asserts on.
- Energy: this tool reads no power rails.
- Whether the key presses moved the timings. Android may give the CPU an interaction boost after a key press. Both
  engines had the same presses.
- A cold load. Each model had just been pushed and checked, so its file was likely in the page cache.
- The thread count :engine ran with. The tool asked for the app's 6; the count :engine picked from its cpuset is not
  logged.
- Accuracy beyond 317 words of English. [The emulator benchmark](2026-12-08-engine-0.6.0.md) and the decision record
  have the fuller record: private clips, LibriSpeech, and FLEURS for v3.
- Other phones and other conditions: one Pixel 10, one night, plugged in.
