#!/usr/bin/env python3
"""The tables of an android/tools/engine-bench-phone.sh run, from the TSVs in its results folder, as Markdown.

  android/tools/engine-bench-phone-summary.py OUT
  android/tools/engine-bench-phone-summary.py --self-test

Held to the commands the run made (OUT/commands.txt): a command without its TSV or rows, a config without a speed run,
a speed run without the three clips, or an accuracy pass that is not the 11 public clips exits 2, so missing data never
makes a table. The APKs each config ran (OUT/apks.tsv: their source and SHA-256s). Per config and speed clip: the
encoder's, the decoder's and the mel's ms and the real-time factor
((mel + encoder + decoder) / audio), median and p90 of the warm runs, with the test process's PSS (median) and peak RSS
(VmHWM, the highest); each speed command's model load (a fresh process each time); through the app's path
(EngineBenchTest#remote) the wall time per call (median, p10 to p90), its real-time factor, and :engine's PSS and peak
RSS; and the WER of the 11 public clips, scored as engine-bench.py scores it (its own words and edits), JFK exact, and
the clips whose words differ between configs of one model. Numbers only: the clips are public.
"""
import csv
import importlib.util
import pathlib
import statistics
import sys
import tempfile
import wave

# engine-bench.py's scoring and clips, so a phone's WER is counted exactly as the emulator's.
_spec = importlib.util.spec_from_file_location("engine_bench", pathlib.Path(__file__).with_name("engine-bench.py"))
bench = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(bench)


class Missing(Exception):
    """Data the run should have made and did not."""


def table(path):
    if not path.is_file():
        raise Missing(f"{path.name} is missing")
    with open(path, newline="") as f:
        found = list(csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE))
    if not found:
        raise Missing(f"{path.name} has no rows")
    return found


def refs():
    with open(bench.PUBLIC / "refs.tsv", newline="") as f:
        return {r["file"]: r["text"] for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE)}


def rank(values, q):
    """The nearest-rank percentile, as engine-bench.py's p90 takes it."""
    return sorted(values)[max(0, round(q * len(values)) - 1)]


def audio_ms(clip):
    with wave.open(str(bench.PUBLIC / clip)) as w:
        return 1000 * w.getnframes() / w.getframerate()


def ms(x):
    return f"{x:,.0f}"


def mb(kb):
    return f"{kb / 1024:,.0f}"


def summary(out):
    config_rows = [line.split("\t") for line in (out / "configs.tsv").read_text().splitlines() if line]
    configs = [row[:3] for row in config_rows]  # name, model, hint; the fourth field is the folder of the APKs it ran
    commands = [line.split() for line in (out / "commands.txt").read_text().splitlines() if line]
    public = sorted(p.name for p in bench.PUBLIC.glob("[0-9j]*.wav"))
    speed, remote, texts = {}, {}, {}
    for method, config, tag in commands:
        path = out / f"{method}-{tag}.tsv"
        if method == "accuracy":
            if not path.is_file():
                raise Missing(f"{path.name} is missing")
            texts[config] = bench.texts(path)
            if sorted(texts[config]) != public:
                raise Missing(f"{path.name} holds {len(texts[config])} clips, not the 11 public clips")
        else:
            rows = table(path)
            if {r["clip"] for r in rows} != set(bench.SPEED_CLIPS):
                raise Missing(f"{path.name} does not hold the three speed clips")
            (speed if method == "speed" else remote).setdefault(config, []).append(rows)
    for name, _, _ in configs:
        if name not in speed:
            raise Missing(f"{name} has no speed run")
        if name not in texts:
            raise Missing(f"{name} has no accuracy pass")

    lines = []
    if (out / "device.txt").is_file():
        lines += [f"Run: {(out / 'device.txt').read_text().strip()}", ""]
    lines += ["Configs: " + "; ".join(f"{n} = {m}, hint {h}" for n, m, h in configs), ""]
    if (out / "apks.tsv").is_file():
        apks = {r[0]: r[1:] for r in (line.split("\t") for line in (out / "apks.tsv").read_text().splitlines() if line)}
        lines += ["| Config | APKs from | App APK SHA-256 | Test APK SHA-256 |", "|---|---|---|---|"]
        lines += [f"| {row[0]} | {apks[row[3]][0]} | {apks[row[3]][1]} | {apks[row[3]][2]} |" for row in config_rows]
        lines.append("")

    lines += ["## Speed: the engine in the test process (EngineBenchTest#speed)", "",
              "| Config | Clip | Runs | Encoder ms p50 / p90 | Decoder ms p50 / p90 | Mel ms p50 | RTF p50 / p90 | "
              "PSS MB p50 | Peak RSS MB |", "|---|---|---|---|---|---|---|---|---|"]
    for name, _, _ in configs:
        rows = [r for part in speed[name] for r in part]
        for clip in bench.SPEED_CLIPS:
            c = [r for r in rows if r["clip"] == clip]
            enc, dec = [float(r["encode_ms"]) for r in c], [float(r["decode_ms"]) for r in c]
            mel = [float(r["mel_ms"]) for r in c]
            rtf = [(m + e + d) / audio_ms(clip) for m, e, d in zip(mel, enc, dec)]
            lines.append(f"| {name} | {clip} ({audio_ms(clip) / 1000:.1f} s) | {len(c)} | "
                         f"{ms(statistics.median(enc))} / {ms(bench.p90(enc))} | "
                         f"{ms(statistics.median(dec))} / {ms(bench.p90(dec))} | {statistics.median(mel):.1f} | "
                         f"{statistics.median(rtf):.3f} / {bench.p90(rtf):.3f} | "
                         f"{mb(statistics.median(int(r['pss_kb']) for r in c))} | "
                         f"{mb(max(int(r['vm_hwm_kb']) for r in c))} |")

    lines += ["", "## Model load", "",
              "| Config | In each speed command, ms by round (the first is the run's first load) | Through :engine |",
              "|---|---|---|"]
    for name, _, _ in configs:
        through = " / ".join(ms(float(part[0]["load_ms"])) for part in remote.get(name, [])) or "none"
        lines.append(f"| {name} | {' / '.join(ms(float(part[0]['load_ms'])) for part in speed[name])} | {through} |")

    lines += ["", "## The app's path into :engine (EngineBenchTest#remote)", ""]
    if remote:
        lines += ["| Config | Clip | Calls | Wall ms p50 (p10 to p90) | RTF p50 | :engine PSS MB p50 | :engine peak RSS MB |",
                  "|---|---|---|---|---|---|---|"]
        for name, _, _ in configs:
            rows = [r for part in remote.get(name, []) for r in part]
            if not rows:
                lines.append(f"| {name} | none | | | | | |")
            for clip in bench.SPEED_CLIPS if rows else []:
                c = [r for r in rows if r["clip"] == clip]
                wall = [float(r["wall_ms"]) for r in c]
                lines.append(f"| {name} | {clip} | {len(c)} | {ms(statistics.median(wall))} ({ms(rank(wall, 0.1))} to "
                             f"{ms(bench.p90(wall))}) | {statistics.median(wall) / audio_ms(clip):.3f} | "
                             f"{mb(statistics.median(int(r['engine_pss_kb']) for r in c))} | "
                             f"{mb(max(int(r['engine_hwm_kb']) for r in c))} |")
    else:
        lines.append("No remote runs.")

    ref = refs()
    words = sum(len(bench.words(ref[f])) for f in public)
    lines += ["", f"## WER, the 11 public clips ({words} words; EngineBenchTest#accuracy)", "",
              "| Config | WER | Errors | JFK exact |", "|---|---|---|---|"]
    for name, _, _ in configs:
        errors = sum(bench.edits(bench.words(ref[f]), bench.words(texts[name][f])) for f in public)
        jfk = bench.words(texts[name]["jfk.wav"]) == bench.words(ref["jfk.wav"])
        lines.append(f"| {name} | {100 * errors / words:.2f}% | {errors} | {'yes' if jfk else 'no'} |")
    for i, (a, model, _) in enumerate(configs):
        for b, other, _ in configs[i + 1:]:
            if model == other:
                differ = sum(bench.words(texts[a][f]) != bench.words(texts[b][f]) for f in public)
                lines += ["", f"{a} and {b}, one model: the words differ on {differ} of 11 clips."]

    lines += ["", "## Conditions", ""]
    for name, _, _ in configs:
        rows = [r for part in speed[name] for r in part]
        calls = [r for part in remote.get(name, []) for r in part]
        thermal = max([int(r["thermal"]) for r in rows] + [int(r[k]) for r in calls for k in ("thermal0", "thermal1")])
        module = " ".join(sorted({r["cpu_variant"] for r in calls})) or "not read"
        lines.append(f"- {name}: {len(speed[name])} speed and {len(remote.get(name, []))} remote rounds, thermal status "
                     f"at most {thermal}, allowed CPUs {' '.join(sorted({r['cpus'] for r in rows}))}, ggml CPU module "
                     f"{module}")
    for extra in ("conditions.tsv", "hot.txt"):
        if (out / extra).is_file():
            lines += [f"- {line}" for line in (out / extra).read_text().splitlines() if line]
    return "\n".join(lines) + "\n"


def self_test():
    """A complete folder gives the tables; a missing TSV, a speed run short of a clip or a short accuracy pass does not."""
    ref = sorted(refs().items())
    clips = bench.SPEED_CLIPS

    def complete(out):  # one config, one round
        (out / "configs.tsv").write_text("a\tm.gguf\ten\t/o/apk/1\n")
        (out / "apks.tsv").write_text("/o/apk/1\t/tmp/old\tf00d\tbeef\n")
        (out / "commands.txt").write_text("speed a a-r1\nremote a a-r1\naccuracy a a\n")
        (out / "speed-a-r1.tsv").write_text(
            "clip\trun\tmel_ms\tencode_ms\tdecode_ms\tvm_hwm_kb\tpss_kb\tthermal\tcpus\tload_ms\n" +
            "".join(f"{c}\t1\t1.0\t100.0\t10.0\t900000\t500000\t0\t0-7\t1500\n" for c in clips))
        (out / "remote-a-r1.tsv").write_text(
            "clip\trun\tstart_ms\twall_ms\tstatus\taudio_ms\tthermal0\tthermal1\tmodel\tvariant\tcpu_variant\tload_ms\t"
            "engine_pss_kb\tengine_hwm_kb\ttext\n" +
            "".join(f"{c}\t1\t0\t120\t0\t1000\t0\t0\tm.gguf\tv\tarmv8.6_1\t1600\t600000\t950000\tx\n" for c in clips))
        (out / "accuracy-a.tsv").write_text("".join(f"{f}\t{t}\n" for f, t in ref))

    broken = {
        "a missing remote TSV": lambda out: (out / "remote-a-r1.tsv").unlink(),
        "a short accuracy pass": lambda out: (out / "accuracy-a.tsv").write_text(
            "".join(f"{f}\t{t}\n" for f, t in ref[1:])),
        "a speed run short of a clip": lambda out: (out / "speed-a-r1.tsv").write_text(
            "\n".join((out / "speed-a-r1.tsv").read_text().splitlines()[:-1]) + "\n"),
    }
    with tempfile.TemporaryDirectory() as tmp:
        out = pathlib.Path(tmp)
        complete(out)
        text = summary(out)
        assert "| a | 0.00% | 0 | yes |" in text, text
        assert "| a | /tmp/old | f00d | beef |" in text, text
        assert "| a | jfk.wav | 1 | 120 (120 to 120) | 0.011 | 586 | 928 |" in text, text
        for what, breaks in broken.items():
            complete(out)
            breaks(out)
            try:
                summary(out)
            except Missing:
                continue
            raise AssertionError(f"{what} made a table")
    print("self-test passed")


def main():
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        return 0
    if len(sys.argv) != 2:
        sys.exit(__doc__.split("\n\n")[1])
    try:
        print(summary(pathlib.Path(sys.argv[1])), end="")
    except (Missing, OSError, KeyError, ValueError) as e:
        print(f"no summary: {e}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
