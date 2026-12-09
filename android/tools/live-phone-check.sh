#!/bin/sh
# Live preview: the phone check that decides the default of Settings > Bubble > Show words while I speak,
# engine only, on a disposable bench copy of the app. The phone owner's own ThumbFree ("the owner's app" below) is
# never installed over, instrumented, stopped or changed.
#
#   android/tools/live-phone-check.sh SERIAL
#
# For a maintainer to run on a phone they own. Every adb call names SERIAL; Gradle only assembles (no connected task).
#   0. The safety rules, from android/tools/phone-safety.sh (engine-bench-phone.sh shares them). A trap, armed as soon
#      as the adb wrapper exists, uninstalls both bench APKs, removes this run's temp files and sends the phone Home,
#      however the script ends, once the run has changed anything on the phone; a run stopped before that (a failed
#      build, a refused APK) has only read it, and leaves it alone. Read-only checks at the start and the end: the
#      owner's app (io.github.kabrapratik28.thumbfree) keeps its versionCode and lastUpdateTime, and
#      enabled_accessibility_services keeps its exact value. A loop keeps the screen on meanwhile (a phone may lock
#      after 2 minutes).
#   1. Builds the bench app (-Pthumbfree.benchApp: <applicationId>.bench) and its test APK (SKIP_BUILD=1 skips the
#      build; LIVE_APK and LIVE_TEST_APK name other APKs), copies both to this run's folder, read-only, and checks the
#      copies (both name the bench packages; the test APK's one instrumentation is the AndroidX runner targeting the
#      bench app), all before the first change on the device, and installs exactly those copies fresh next to the
#      owner's app (no engine-env.txt there). Pushes the Parakeet Unified GGUF from the Hugging Face cache (or else
#      ~/.cache/thumbfree/models) into the bench app's files (adb push to /data/local/tmp, run-as cp, the temp copy
#      removed) and checks its SHA-256 against the catalog.
#   2. LivePreviewPhoneTest#take in the bench package (RemoteEngine and :engine; no bubble, no accessibility service, no
#      UiAutomator): for ROUNDS rounds (3), the offline path alone against the offline path with the preview's stream,
#      30 s and 60 s of JFK at real time, in a shuffled order, each once the phone is back at thermal status 0 (at most
#      COOL_S s, 300) and under a Perfetto trace of the power rails. LONG_S=900 adds one take that long with the preview
#      on. QUICK=1: one round of 30 s takes, no cooling.
#   3. android/tools/live-phone-summary.py writes $OUT/summary.md: the table and the rules for turning the preview on by
#      default (it keeps up at a real-time factor of 0.35 or better, the same final text with and without it, stop to
#      text at most 100 ms slower, energy per minute at most 2 times, thermal status at most 1, :engine's peak RSS
#      readable and under 1.2 GB), held to the exact list of takes the run made ($OUT/expected.txt). Anything but a
#      pass, a rule failed (1) or not decided (2: no power rails, a take missing), fails the run.
# A failed check is counted and the run goes on; the cleanup still runs, and the script exits nonzero if any failed, if
# a step stopped the run, or if a signal interrupted it (130 for INT, 143 for TERM, 129 for HUP). Results in OUT
# (/tmp/live-phone/<time>).
set -u
S=${1:?usage: android/tools/live-phone-check.sh SERIAL}
NAME=live-check
OUT=${OUT:-/tmp/live-phone/$(date +%Y%m%d-%H%M%S)}
RUN=live-check-$(date +%Y%m%d%H%M%S) # this run's directory in the bench app's files/bench, and its temp files' prefix
BUILT_APK=${LIVE_APK:-}
BUILT_TAPK=${LIVE_TEST_APK:-}
PERFETTO_CONFIG=/data/misc/perfetto-configs/$RUN.pbtxt # the power-rail trace's config, pushed once
DEVICE_TEMP="/data/misc/perfetto-traces/$RUN-* $PERFETTO_CONFIG"
. "$(dirname "$0")/phone-safety.sh"
MODEL=parakeet-unified-en-0.6b-Q8_0.gguf
if [ "${QUICK:-0}" = 1 ]; then ROUNDS=${ROUNDS:-1}; LENGTHS=30; COOL_S=${COOL_S:-0}; else ROUNDS=${ROUNDS:-3}; LENGTHS="30 60"; fi

TPID=
on_stop() { [ -z "$TPID" ] || a shell kill "$TPID" 2> /dev/null; }
arm
begin
say "output in $OUT, run directory files/bench/$RUN"
cat "$OUT/owner-start.txt"
echo "serial $S model $(a shell getprop ro.product.model | tr -d '\r') rounds $ROUNDS lengths $LENGTHS long ${LONG_S:-0}" \
    "commit $(git -C "$ROOT" rev-parse --short HEAD)" > "$OUT/device.txt"
keep_awake

# 1. The bench app and its model.
build_bench
check_apks
install_bench
push_model "$MODEL"

# The power rails every 250 ms, from a config file (so perfetto's stdin is /dev/null, like every adb call's).
cat > "$OUT/perfetto.pbtxt" << 'PBTXT'
buffers { size_kb: 32768 fill_policy: RING_BUFFER }
data_sources { config { name: "android.power" android_power_config { battery_poll_ms: 250 collect_power_rails: true } } }
write_into_file: true
file_write_period_ms: 5000
flush_period_ms: 20000
duration_ms: 3600000
PBTXT
a push "$OUT/perfetto.pbtxt" "$PERFETTO_CONFIG" > /dev/null 2>&1 || fail "pushing the trace config (no power rails)"

# 2. The takes: each round's shuffled, the long take after the last round; expected.txt lists them all first.
takes() {
    if [ "$1" -le "$ROUNDS" ]; then
        for l in $LENGTHS; do printf 'off %s\non %s\n' "$l" "$l"; done |
            awk -v r="$1" 'BEGIN { srand(r) } { print rand() "\t" $1 "-" $2 }' | sort -n | cut -f2
    elif [ "${LONG_S:-0}" -gt 0 ]; then
        echo "on-$LONG_S"
    fi
}
r=1
while [ $r -le $((ROUNDS + 1)) ]; do
    for t in $(takes $r); do echo "${t%-*} ${t#*-} $r" >> "$OUT/expected.txt"; done
    r=$((r + 1))
done
r=1
while [ $r -le $((ROUNDS + 1)) ]; do
    for t in $(takes $r); do
        mode=${t%-*}
        seconds=${t#*-}
        tag=$t-r$r
        cool || fail "$tag started above thermal status 0"
        say "$tag (thermal $(thermal))"
        trace=/data/misc/perfetto-traces/$RUN-$tag.pftrace
        TPID=$(a shell perfetto --background --txt -c "$PERFETTO_CONFIG" -o "$trace" 2> /dev/null | tr -d '\r' | tail -1)
        a shell am instrument -w -e live_check 1 -e class io.github.kabrapratik28.thumbfree.bench.LivePreviewPhoneTest#take \
            -e mode "$mode" -e seconds "$seconds" -e out "$RUN" -e tag "$tag" "$RUNNER" > "$OUT/log/$tag.txt" 2>&1
        grep -q "^OK (1 test)" "$OUT/log/$tag.txt" || fail "$tag, see $OUT/log/$tag.txt"
        sleep 3 # rail samples past the take's end
        if [ -n "$TPID" ]; then
            a shell kill "$TPID" 2> /dev/null
            i=0
            while a shell kill -0 "$TPID" 2> /dev/null && [ $i -lt 20 ]; do sleep 1; i=$((i + 1)); done # it writes on exit
            a pull "$trace" "$OUT/$tag.pftrace" > /dev/null 2>&1 || say "no power-rail trace for $tag"
            a shell rm -f "$trace"
            TPID=
        fi
        for f in "take-$tag.tsv:$tag.tsv" "take-$tag.txt:$tag.txt" "env-$tag.txt:env-$tag.txt"; do
            a exec-out run-as "$BENCH" cat "files/bench/$RUN/${f%%:*}" > "$OUT/${f#*:}" 2> /dev/null || fail "no ${f%%:*}"
        done
    done
    r=$((r + 1))
done

# 3. The table and the rules: written first, its exit status kept, then shown.
python3 "$ROOT/tools/live-phone-summary.py" "$OUT" > "$OUT/summary.md" 2>&1
status=$?
cat "$OUT/summary.md"
case $status in
    0) ;;
    2) fail "the summary could not decide (a take, a pair or the power rails missing; see summary.md)" ;;
    *) fail "the summary failed (a rule, bad data or an error; see summary.md)" ;;
esac
