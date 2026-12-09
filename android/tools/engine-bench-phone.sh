#!/bin/sh
# Engine bench on a phone: the speed, memory and WER of speech models through EngineBenchTest, on a disposable bench
# copy of the app. The phone owner's own ThumbFree ("the owner's app" below) is never installed over, instrumented,
# stopped or changed.
#
#   android/tools/engine-bench-phone.sh SERIAL NAME[@APKDIR]=MODEL[:HINT]...
#   e.g. unified=parakeet-unified-en-0.6b-Q8_0.gguf:en v3=parakeet-tdt-0.6b-v3-Q8_0.gguf
#        canary=canary-180m-flash-Q8_0.gguf:en
#   or two builds: unified-old@/tmp/old=parakeet-unified-en-0.6b-Q8_0.gguf:en
#        unified-new@/tmp/new=parakeet-unified-en-0.6b-Q8_0.gguf:en
#
# For a maintainer to run on a phone they own, under its device lock. Every adb call names SERIAL; Gradle only assembles
# (no connected task). A config is a name, the folder of the APKs it runs (APKDIR, holding app-debug.apk and
# app-debug-androidTest.apk built with -Pthumbfree.benchApp; without one, this checkout's build), a GGUF that
# phone-safety.sh's catalog_sha256 knows, and the language hint (none without one, as the app gives the multilingual
# model). Configs with different folders compare builds, so their test APKs must hold the same EngineBenchTest.
#   0. Before anything reaches the phone: the configs, every knob below a whole number (adb shell joins its arguments
#      into the phone's command line), OUT a new or empty folder, and the clips exactly the 11 that
#      testdata/public-bench/refs.tsv names. Then the safety rules of android/tools/phone-safety.sh, as
#      android/tools/live-phone-check.sh keeps them. A trap uninstalls both bench APKs, checks they are gone, removes
#      this run's temp files (only those: this script sets no other path for the cleanup) and sends the phone Home,
#      however the script ends, once the run has changed anything on the phone; a run stopped before that has only read
#      it, and leaves it alone. Read-only checks at the start and the end: the owner's app
#      (io.github.kabrapratik28.thumbfree) keeps its versionCode and lastUpdateTime, or stays not installed if it was
#      not at the start, and enabled_accessibility_services keeps its exact value (a bench copy whose accessibility
#      service is on stops the run unchanged, unless the phone's owner allows the run to turn it off:
#      ALLOW_BENCH_A11Y_OFF=1). Before every test command too, read-only: the owner's state is the start's (or the one
#      the owner allowed), and the screen is on and unlocked; else the run stops there (nothing here wakes or unlocks a
#      phone).
#      Meanwhile two Scroll Lock presses every 15 s, which leave Scroll Lock as it was, keep the screen on: a Pixel 10
#      on Android 17 counts them as activity, where it does not count live-phone-check.sh's trackball roll, so a device
#      admin's 2 minute timeout does not lock it mid-run. The cleanup stops them.
#   1. Builds the bench app (-Pthumbfree.benchApp: <applicationId>.bench) and its test APK if a config has no APKDIR
#      (SKIP_BUILD=1 skips the build; BENCH_APK and BENCH_TEST_APK name other APKs). Copies each pair of APKs to this
#      run's folder, read-only, and checks the copies: both name the bench packages, the test APK's one instrumentation
#      is the AndroidX runner targeting the bench app, and dexdump finds EngineBenchTest's classes the same in every
#      test APK. Checks that /data has room for the models with 512 MB to spare. All this before the first change on
#      the device; then it installs exactly the first config's copies fresh next to the owner's app (no engine-env.txt
#      there), and before each command of a config with other copies, adb install -r puts those in place, which keeps
#      the bench app's files. Pushes each config's GGUF from the Hugging Face cache or else ~/.cache/thumbfree/models
#      into the bench app's files (adb push to /data/local/tmp, run-as cp, the temp copy removed) and checks its SHA-256
#      against the catalog; then the 11 public clips of testdata/public-bench, the same way. No private audio goes to
#      the phone.
#   2. ROUNDS rounds (3), the configs in turn, in reverse order every other round (so list two builds' configs
#      alternately to alternate the builds): EngineBenchTest#speed (the engine in the test process, THREADS threads (4),
#      as engine-bench.py runs it: one warm-up, then RUNS (10) runs on each of a 3.7 s clip, JFK (11 s) and a 29.4 s
#      clip), then EngineBenchTest#remote (the app's path into the bench app's :engine, with Silero alongside and
#      REMOTE_THREADS (6, the app's cap; :engine keeps its fast cores' count): REMOTE_RUNS (5) calls per clip, 2 s
#      apart). Each timed command starts once the phone is back at thermal status 0 (at most COOL_S s, 300); a phone
#      still warmer then ends the rounds, so it takes fewer, and the summary says how many. Then
#      EngineBenchTest#accuracy, the 11 public clips once per config. The battery's level and temperature, the skin
#      temperature and the thermal status are recorded at the start and the end ($OUT/conditions.tsv).
#   3. android/tools/engine-bench-phone-summary.py writes $OUT/summary.md: the APKs each config ran, per config and
#      clip the encoder, decoder and real-time factor (median and p90), PSS and peak RSS, the load times, :engine's wall
#      time, PSS and peak RSS, and the WER of the public clips, held to the list of commands the run made
#      ($OUT/commands.txt). Missing data fails.
# QUICK=1: one round, 2 runs and 1 call per clip, no cooling. A failed check is counted and the run goes on; the cleanup
# still runs, and the script exits nonzero if any failed, if a step stopped the run, or if a signal interrupted it (130
# for INT, 143 for TERM, 129 for HUP); a refused config, knob, OUT or clip list exits 2. Results in OUT, a new folder
# (/tmp/engine-bench-phone/<time>).
set -u
S=${1:?usage: android/tools/engine-bench-phone.sh SERIAL NAME[@APKDIR]=MODEL[:HINT]...}
shift
NAME=engine-bench
OUT=${OUT:-/tmp/engine-bench-phone/$(date +%Y%m%d-%H%M%S)}
# A used folder would mix an old run's commands, failures and TSVs into this one's summary.
[ ! -e "$OUT" ] || [ -z "$(ls -A "$OUT" 2> /dev/null)" ] || { echo "OUT $OUT is not empty: name a new folder" >&2; exit 2; }
RUN=engine-bench-$(date +%Y%m%d%H%M%S) # this run's directory in the bench app's files/bench, and its temp files' prefix
BUILT_APK=${BENCH_APK:-}
BUILT_TAPK=${BENCH_TEST_APK:-}
DEVICE_TEMP= # the cleanup removes this run's /data/local/tmp files and nothing else, whatever the environment says
. "$(dirname "$0")/phone-safety.sh"
PUBLIC=$(cd "$ROOT/.." && pwd)/testdata/public-bench
CLIPS=1272-141231-0017.wav,jfk.wav,1272-128104-0004.wav # 3.7 s, 11 s, 29.4 s: engine-bench.py's speed clips
if [ "${QUICK:-0}" = 1 ]; then ROUNDS=${ROUNDS:-1}; RUNS=${RUNS:-2}; REMOTE_RUNS=${REMOTE_RUNS:-1}; COOL_S=${COOL_S:-0}
else ROUNDS=${ROUNDS:-3}; RUNS=${RUNS:-10}; REMOTE_RUNS=${REMOTE_RUNS:-5}; fi
THREADS=${THREADS:-4}
REMOTE_THREADS=${REMOTE_THREADS:-6} # ThreadPolicy.MAX_THREADS, what the app's queue asks :engine for
COOL_S=${COOL_S:-300}
for knob in ROUNDS RUNS REMOTE_RUNS THREADS REMOTE_THREADS COOL_S; do
    eval "value=\$$knob" # the knob's value, read and never run
    whole "$knob" "$value"
    [ "$knob" = COOL_S ] || [ "$value" -gt 0 ] || { echo "$knob must be at least 1" >&2; exit 2; }
done
# The clips refs.tsv names, plain file names, and the folder's clips exactly those: a WAV dropped into the folder by
# mistake goes nowhere, and the summary scores the same 11.
CLIPFILES=$(awk -F '\t' 'NR > 1 && $1 != "" { print $1 }' "$PUBLIC/refs.tsv")
set -f # the names are checked before the host could expand one
for f in $CLIPFILES; do
    printf '%s' "$f" | grep -Eq '^[A-Za-z0-9._-]+\.wav$' && [ -f "$PUBLIC/$f" ] ||
        { echo "refs.tsv names $f, which is not a clip in $PUBLIC" >&2; exit 2; }
done
set +f
listed=$(printf '%s\n' $CLIPFILES | sort)
[ "$listed" = "$(cd "$PUBLIC" && ls -1 [0-9j]*.wav | sort)" ] && [ "$(printf '%s\n' "$listed" | wc -l)" -eq 11 ] ||
    { echo "$PUBLIC holds other clips than the 11 refs.tsv names" >&2; exit 2; }

# The configs, checked before anything else: NAME[@APKDIR]=MODEL[:HINT], a catalog model, each name once, an APKDIR
# with both APKs. Each APK source (a folder, or this checkout's build) gets its folder of checked copies, $OUT/apk/<n>.
[ $# -gt 0 ] || { echo "usage: android/tools/engine-bench-phone.sh SERIAL NAME[@APKDIR]=MODEL[:HINT]..." >&2; exit 2; }
: > "$OUT/configs.tsv"
: > "$OUT/sets.tsv"
for spec in "$@"; do
    head=${spec%%=*} rest=${spec#*=}
    name=${head%%@*} src=${head#*@}
    if [ "$src" = "$head" ]; then src=build
    elif [ -f "$src/app-debug.apk" ] && [ -f "$src/app-debug-androidTest.apk" ]; then src=$(cd "$src" && pwd)
    else src=; fi
    model=${rest%%:*} hint=${rest#*:}
    [ "$hint" != "$rest" ] || hint=none
    if ! printf '%s' "$name" | grep -Eq '^[a-z0-9][a-z0-9-]*$' || [ "$head" = "$spec" ] || [ -z "$src" ] ||
        ! catalog_sha256 "$model" > /dev/null || ! printf '%s' "$hint" | grep -Eq '^[a-z]{2,3}$|^none$' ||
        cut -f1 "$OUT/configs.tsv" | grep -qx "$name"; then
        echo "bad config $spec: NAME[@APKDIR]=MODEL[:HINT], a folder with app-debug.apk and app-debug-androidTest.apk," \
            "a catalog GGUF, a language code or none, each name once" >&2
        exit 2
    fi
    cset=$(awk -F '\t' -v s="$src" '$2 == s { print $1 }' "$OUT/sets.tsv")
    if [ -z "$cset" ]; then
        cset=$OUT/apk/$(($(wc -l < "$OUT/sets.tsv") + 1))
        printf '%s\t%s\n' "$cset" "$src" >> "$OUT/sets.tsv"
    fi
    printf '%s\t%s\t%s\t%s\n' "$name" "$model" "$hint" "$cset" >> "$OUT/configs.tsv"
done
NAMES=$(cut -f1 "$OUT/configs.tsv")
REVERSED=$(printf '%s\n' "$NAMES" | sed -n '1!G;h;$p')
# A config's model (2), hint (3) or folder of checked copies (4).
field() { awk -F '\t' -v n="$1" -v f="$2" '$1 == n { print $f }' "$OUT/configs.tsv"; }

arm
begin
say "output in $OUT, run directory files/bench/$RUN"
cat "$OUT/owner-start.txt"
echo "serial $S model $(a shell getprop ro.product.model | tr -d '\r') android $(a shell getprop ro.build.version.release |
    tr -d '\r') rounds $ROUNDS runs $RUNS remote_runs $REMOTE_RUNS threads $THREADS remote_threads $REMOTE_THREADS" \
    "tool commit $(git -C "$ROOT" rev-parse --short HEAD)" > "$OUT/device.txt"
keep_awake "keyevent KEYCODE_SCROLL_LOCK KEYCODE_SCROLL_LOCK" 15

skin() { # the skin temperature the thermal HAL reports now, in degrees C
    a shell dumpsys thermalservice 2> /dev/null | tr -d '\r' | sed -n '/^Current temperatures from HAL:/,/^[A-Z]/p' |
        sed -n 's/.*mValue=\([-0-9.]*\), mType=3,.*/\1/p' | head -1
}
conditions() { # $1: start or end
    battery=$(a shell dumpsys battery | tr -d '\r')
    printf '%s\t%s\tlevel=%s\ttemperature_c=%s\tskin_c=%s\tthermal=%s\n' "$1" "$(date +%H:%M:%S)" \
        "$(printf '%s\n' "$battery" | sed -n 's/^ *level: //p')" \
        "$(printf '%s\n' "$battery" | sed -n 's/^ *temperature: //p' | awk '{ printf "%.1f", $1 / 10 }')" \
        "$(skin)" "$(thermal)" | tee -a "$OUT/conditions.tsv"
}
# Before every test command, read-only: the owner's state as it was, and the screen on and unlocked.
ready() {
    owner_unmoved || { fail "the owner's app or the accessibility services changed during the run"; exit 1; }
    awake || {
        fail "the phone's screen is not on and unlocked, or adb could not tell; nothing here wakes or unlocks it"
        exit 1
    }
}
# One EngineBenchTest method in the bench package: $1 the method, $2 the config, $3 the results' tag, then its own
# arguments. Its TSV comes to $OUT; commands.txt lists every command, for the summary.
bench() {
    method=$1 config=$2 tag=$3
    shift 3
    echo "$method $config $tag" >> "$OUT/commands.txt"
    a shell am instrument -w -e engine_bench 1 -e class "io.github.kabrapratik28.thumbfree.bench.EngineBenchTest#$method" \
        -e model "$(field "$config" 2)" -e lang "$(field "$config" 3)" -e out "$RUN" -e tag "$tag" "$@" "$RUNNER" \
        > "$OUT/log/$method-$tag.txt" 2>&1
    grep -q "^OK (1 test)" "$OUT/log/$method-$tag.txt" || fail "$method $tag, see $OUT/log/$method-$tag.txt"
    a exec-out run-as "$BENCH" cat "files/bench/$RUN/$method-$tag.tsv" > "$OUT/$method-$tag.tsv" 2> /dev/null ||
        fail "no $method-$tag.tsv"
}
HOT=
# A timed command, with its config's APKs, once the phone is back at thermal status 0; if it does not cool down in
# time, the rounds end.
timed() {
    use_set "$(field "$2" 4)"
    ready
    if ! cool; then
        HOT=1
        say "still at thermal status $(thermal) after ${COOL_S:-300} s: the rounds end before $1 $3"
        echo "hot before $1 $3" >> "$OUT/hot.txt"
        return 1
    fi
    say "$1 $3 (thermal $(thermal), skin $(skin) C)"
    bench "$@"
}

# The classes of EngineBenchTest in test APK $1 as dexdump disassembles them, without what depends on the rest of its
# dex file (offsets and table indices): two builds of one source give the same text.
bench_classes() {
    python3 - "$(ls -d "$HOME"/Library/Android/sdk/build-tools/* | tail -1)/dexdump" "$1" << 'EOF'
import re, subprocess, sys, tempfile, zipfile
dexdump, apk = sys.argv[1:]
blocks = []
with tempfile.TemporaryDirectory() as tmp, zipfile.ZipFile(apk) as z:
    for name in z.namelist():
        if re.fullmatch(r"classes\d*\.dex", name):
            text = subprocess.run([dexdump, "-d", z.extract(name, tmp)], capture_output=True, check=True).stdout
            for block in re.split(r"\n(?=Class #)", text.decode("utf-8", "replace")):
                if re.search(r"Class descriptor *: 'Lio/github/kabrapratik28/thumbfree/bench/EngineBenchTest[;$]", block):
                    block = re.sub(r"(?m)^Class #.*\n", "", block)
                    block = re.sub(r"(?m)^[0-9a-f]+:[0-9a-f .]*\|(\[[0-9a-f]+\] )?", "|", block)
                    blocks.append(re.sub(r"(@|_idx *: )[0-9a-f]+", r"\1", block))
print("\n".join(sorted(blocks)), end="")
EOF
}

# 1. The bench app, the models and the clips.
if cut -f2 "$OUT/sets.tsv" | grep -qx build; then build_bench; fi
while IFS="$(printf '\t')" read -r cset src; do
    if [ "$src" = build ]; then check_apks "$BUILT_APK" "$BUILT_TAPK" "$cset"
    else check_apks "$src/app-debug.apk" "$src/app-debug-androidTest.apk" "$cset"; fi
    bench_classes "$TAPK" > "$cset/engine-bench-test.txt" 2>> "$OUT/log/dexdump.txt" && [ -s "$cset/engine-bench-test.txt" ] ||
        { fail "reading EngineBenchTest's classes in $TAPK, see $OUT/log/dexdump.txt"; exit 1; }
    first=${first:-$cset}
    cmp -s "$first/engine-bench-test.txt" "$cset/engine-bench-test.txt" ||
        { fail "$src's EngineBenchTest is not that of the first config's APKs: the builds would not be measured alike"; exit 1; }
    printf '%s\t%s\t%s\t%s\n' "$cset" "$src" "$(shasum -a 256 < "$APK" | cut -d' ' -f1)" \
        "$(shasum -a 256 < "$TAPK" | cut -d' ' -f1)" >> "$OUT/apks.tsv"
done < "$OUT/sets.tsv"
room_for $(cut -f2 "$OUT/configs.tsv" | sort -u)
install_bench "$(field "$(printf '%s\n' "$NAMES" | head -1)" 4)"
for model in $(cut -f2 "$OUT/configs.tsv" | sort -u); do
    say "pushing $model"
    push_model "$model"
done
a shell "mkdir -p /data/local/tmp/$RUN-clips" || { fail "making the clips' temp folder"; exit 1; }
(cd "$PUBLIC" && a push $CLIPFILES "/data/local/tmp/$RUN-clips/") > /dev/null 2>&1 || { fail "pushing the public clips"; exit 1; }
a shell "run-as $BENCH sh -c 'mkdir -p files/bench/public && cp /data/local/tmp/$RUN-clips/*.wav files/bench/public/'" ||
    { fail "copying the clips into $BENCH"; exit 1; }
a shell "rm -rf /data/local/tmp/$RUN-clips" || fail "removing the clips' temp folder"
n=$(a shell "run-as $BENCH ls files/bench/public" | tr -d '\r' | grep -c '\.wav$')
[ "$n" = 11 ] || { fail "$n public clips on the phone, not 11"; exit 1; }

# 2. The rounds, then the WER pass.
conditions start
r=1
while [ $r -le "$ROUNDS" ] && [ -z "$HOT" ]; do
    if [ $((r % 2)) = 1 ]; then order=$NAMES; else order=$REVERSED; fi
    for c in $order; do
        timed speed "$c" "$c-r$r" -e clips "$CLIPS" -e runs "$RUNS" -e threads "$THREADS" || break
    done
    for c in $order; do
        [ -z "$HOT" ] || break
        timed remote "$c" "$c-r$r" -e clips "$CLIPS" -e runs "$REMOTE_RUNS" -e threads "$REMOTE_THREADS" || break
    done
    r=$((r + 1))
done
for c in $NAMES; do
    use_set "$(field "$c" 4)"
    ready
    say "accuracy $c"
    bench accuracy "$c" "$c" -e dir public -e threads "$THREADS"
done
conditions end

# 3. The tables, written first, their exit status kept, then shown.
python3 "$ROOT/tools/engine-bench-phone-summary.py" "$OUT" > "$OUT/summary.md" 2>&1 || fail "the summary (see summary.md)"
cat "$OUT/summary.md"
