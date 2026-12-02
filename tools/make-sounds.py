#!/usr/bin/env python3
"""Makes ThumbFree's start and stop sounds, Drop and Tick, from scratch: no samples and no third-party audio.

  tools/make-sounds.py <out dir>         writes sound_drop_start.wav, sound_drop_stop.wav, sound_tick_start.wav and
                                         sound_tick_stop.wav there
  tools/make-sounds.py --check [dir ...] makes the four sounds in memory and exits 1 if a file in each dir is missing or
                                         any of its samples differs by more than 2 PCM16 steps, so the files the apps
                                         ship and this script stay in step. With no dir it checks every sounds folder
                                         there is: android/app/src/main/res/raw, and ios/App/Sounds when it exists

Drop is a short bloop that rises to start and falls to stop. Tick is a soft wooden tick to start and two lower ticks to
stop. Each sound is made of sine tones with soft attacks, a light room tail made from noise, and a 15 ms fade, and is
set to -12 dB RMS over the loud part, a little less where the peak ceiling comes first (Tick, by 0.4 dB), with peaks at
most -1 dBFS. 48 kHz mono PCM16.

The noise is seeded. The first script made six candidate sets from one generator seeded with 7, and the owner picked
Drop and Tick from its files by ear. Here each set's noise starts from the PCG64 state that seed 7 had reached at that
point (TICK_STRIKES, DROP_ROOMS, TICK_ROOMS), so the files are byte for byte the ones picked, come out the same on every
run, and one set never depends on another. The apps ship the files as they come out, in android/app/src/main/res/raw/
and ios/App/Sounds/. Needs numpy (made with numpy 2.3).

The states only keep the approved bytes; nothing else depends on them. A deliberate change to a sound may reseed freely
(any PCG64 state, or np.random.default_rng(n)). If --check fails after a numpy upgrade, its random streams changed:
reseed, listen to the result, and write every folder again.
"""
import os
import sys
import wave

import numpy as np

SR = 48_000
# The generator states these sounds were approved with, so the files stay the ones the owner picked.
TICK_STRIKES = {"state": 0xc0453c563d9165164a4a1acc36bb91f8, "inc": 0xc4751896ce8acebf66887f5ac070d959}
DROP_ROOMS = {"state": 0x22e2fbff46d05f01f0f75b735fcf6827, "inc": 0xc4751896ce8acebf66887f5ac070d959}
TICK_ROOMS = {"state": 0x80b63183b2e8b5b8fce66dd0209b405f, "inc": 0xc4751896ce8acebf66887f5ac070d959}
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ANDROID = os.path.join(ROOT, "android", "app", "src", "main", "res", "raw")
IOS = os.path.join(ROOT, "ios", "App", "Sounds")
# Room for the rounding of another numpy build or CPU; a change you could hear moves samples by far more.
TOLERANCE = 2


def t_axis(seconds):
    return np.arange(int(SR * seconds)) / SR


def envelope(n, attack_s, tau_s):
    """A raised-cosine attack, so the sound starts without a click, then an exponential decay."""
    t = np.arange(n) / SR
    a = np.clip(t / max(attack_s, 1e-4), 0, 1)
    a = 0.5 - 0.5 * np.cos(np.pi * a)
    return a * np.exp(-t / tau_s)


def glide(f0, f1, seconds, glide_s, attack=0.006, tau=0.12, harmonics=((1, 1.0), (2, 0.18))):
    """A tone whose pitch moves from f0 to f1 over glide_s (fast at first, then settling): Drop's bloop."""
    t = t_axis(seconds)
    k = np.clip(t / glide_s, 0, 1)
    k = 1 - (1 - k) ** 3
    f = f0 * (f1 / f0) ** k
    phase = 2 * np.pi * np.cumsum(f) / SR
    out = sum(a * np.sin(h * phase) for h, a in harmonics)
    return out * envelope(len(t), attack, tau)


def tick(freq, rng, seconds=0.09):
    """A soft wooden tick: a short high click over a small low body, with a 4 ms burst of noise for the strike."""
    t = t_axis(seconds)
    click = (np.sin(2 * np.pi * freq * t) + 0.4 * np.sin(2 * np.pi * freq * 2.01 * t)) * envelope(len(t), 0.0008, 0.012)
    body = 0.6 * np.sin(2 * np.pi * freq / 3 * t) * envelope(len(t), 0.002, 0.035)
    noise = 0.15 * rng.normal(0, 1, len(t)) * envelope(len(t), 0.0003, 0.004)
    return click + body + noise


def place(parts, total_s):
    """Mixes (offset in seconds, signal) parts into one buffer total_s long."""
    out = np.zeros(int(SR * total_s))
    for at, sig in parts:
        i = int(SR * at)
        j = min(len(out), i + len(sig))
        out[i:j] += sig[: j - i]
    return out


def room(x, rng, rt60, wet):
    """A light, short room, so the sound is not bone dry: a decaying noise impulse response, softened, mixed in."""
    n = int(SR * rt60)
    t = np.arange(n) / SR
    ir = rng.normal(0, 1, n) * np.exp(-6.9 * t / rt60)
    ir = np.convolve(ir, np.ones(8) / 8, mode="same")  # takes the edge off the highs
    ir /= np.sqrt(np.sum(ir ** 2))
    tail = np.convolve(x, ir)[: len(x) + n]
    tail = np.pad(tail, (0, len(x) + n - len(tail)))
    dry = np.concatenate([x, np.zeros(n)])
    return (1 - wet) * dry + wet * tail


def finish(x, target_rms_db=-12.0, peak_db=-1.0):
    """Trims the silent end (below -40 dB of the peak), fades the last 15 ms, and sets the loudness: the RMS of the loud
    part to target_rms_db, so the sounds match, then a peak ceiling, so none clips. Where the ceiling comes first the
    sound ends up a little quieter."""
    env = np.abs(x)
    thr = env.max() * 10 ** (-40 / 20)
    end = np.max(np.nonzero(env > thr)) + 1
    x = x[:end]
    fade = min(len(x), int(0.015 * SR))
    x[-fade:] *= np.linspace(1, 0, fade)
    loud = x[np.abs(x) > np.abs(x).max() * 0.1]
    x = x * (10 ** (target_rms_db / 20) / np.sqrt(np.mean(loud ** 2)))
    peak = np.abs(x).max()
    ceiling = 10 ** (peak_db / 20)
    if peak > ceiling:
        x *= ceiling / peak
    return x


def generator(state):
    """A PCG64 generator at one of the states above."""
    bits = np.random.PCG64()
    bits.state = {"bit_generator": "PCG64", "state": state, "has_uint32": 0, "uinteger": 0}
    return np.random.Generator(bits)


def drop_sounds():
    """Drop's start and stop: a bloop that rises from 420 to 1150 Hz and one that falls back, each in a light room.
    The stop's room draws its noise after the start's, as the sounds were approved."""
    rooms = generator(DROP_ROOMS)
    return (room(glide(420, 1150, .30, .045, tau=.09), rooms, .35, .14),
            room(glide(1150, 420, .34, .07, tau=.11), rooms, .35, .14))


def tick_sounds():
    """Tick's start and stop: a tick at 2 kHz, then two lower ones 75 ms apart, in a shorter, drier room so they stay
    crisp. The strikes draw their noise in that order, then the rooms, as the sounds were approved."""
    strikes = generator(TICK_STRIKES)
    start = tick(2000, strikes)
    stop = place([(0, tick(1500, strikes)), (.075, tick(1200, strikes))], .2)
    rooms = generator(TICK_ROOMS)
    return room(start, rooms, .18, .08), room(stop, rooms, .18, .08)


def render():
    """The four sounds as PCM16 samples, by name (drop_start, drop_stop, tick_start, tick_stop)."""
    sounds = {}
    for name, make in (("drop", drop_sounds), ("tick", tick_sounds)):
        for kind, x in zip(("start", "stop"), make()):
            sounds[f"{name}_{kind}"] = np.clip(np.round(finish(x) * 32767), -32768, 32767).astype("<i2")
    return sounds


def write(path, samples):
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(samples.tobytes())


def compare(path, new):
    """None when the file at path holds new to within TOLERANCE, else what is wrong with it."""
    if not os.path.exists(path):
        return "missing"
    with wave.open(path) as w:
        form = (w.getnchannels(), w.getsampwidth(), w.getframerate())
        old = np.frombuffer(w.readframes(w.getnframes()), "<i2")
    if form != (1, 2, SR):
        return f"{form[0]} channels, {8 * form[1]} bits, {form[2]} Hz, not mono 16-bit {SR} Hz"
    if len(old) != len(new):
        return f"{len(old)} samples, {len(new)} expected"
    diff = int(np.abs(old.astype(np.int32) - new.astype(np.int32)).max())
    return f"samples differ by up to {diff}" if diff > TOLERANCE else None


def main():
    args = sys.argv[1:]
    if args[:1] == ["--check"]:
        bad = 0
        sounds = render()
        # Android always, so its files can't go missing unseen; iOS once its copies exist, so they can't drift either.
        defaults = [os.path.relpath(f) for f in (ANDROID, IOS) if f == ANDROID or os.path.isdir(f)]
        for folder in args[1:] or defaults:
            for name, samples in sounds.items():
                path = os.path.join(folder, f"sound_{name}.wav")
                problem = compare(path, samples)
                bad += problem is not None
                print(f"{path}: {problem or 'in step'}")
        if bad:
            sys.exit(f"{bad} file(s) out of step: run tools/make-sounds.py <dir> and listen to the result"
                     " (after a numpy upgrade, reseed first, as the header says)")
    elif len(args) == 1 and not args[0].startswith("-"):
        os.makedirs(args[0], exist_ok=True)
        for name, samples in render().items():
            path = os.path.join(args[0], f"sound_{name}.wav")
            write(path, samples)
            peak = 20 * np.log10(np.abs(samples.astype(np.int32)).max() / 32768)
            print(f"{path}: {len(samples) / SR * 1000:.0f} ms, peak {peak:.1f} dBFS, {os.path.getsize(path)} bytes")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
