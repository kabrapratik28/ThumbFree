# Phone scripts: the safety rules that keep the phone owner's own ThumbFree ("the owner's app") as it is, shared by
# android/tools/live-phone-check.sh and android/tools/engine-bench-phone.sh. Sourced, never run. Before sourcing, a
# script sets S (the serial), NAME (its log prefix), OUT (its results folder, made here) and RUN (this run's directory
# in the bench app's files/bench, and its temp files' prefix in /data/local/tmp); it may set BUILT_APK and BUILT_TAPK
# (other APKs than the bench build's) and DEVICE_TEMP (more device paths for the cleanup to remove), and redefine
# on_stop, which the cleanup calls first. Every adb call names S, with /dev/null as its stdin.
# Checked as soon as it is sourced, before anything reaches the phone: RUN is a script's own name and time, every word
# of DEVICE_TEMP contains RUN and no "..", so the cleanup's rm -rf can only name this run's files, and COOL_S, if set,
# is a whole number. Any of these wrong stops the script (exit 2).
#   arm            The trap: once the run has changed anything on the phone (STARTED), it uninstalls both bench APKs,
#                  checks they are gone, removes this run's temp files and sends the phone Home, however the script
#                  ends; a run stopped before that has only read the phone, and leaves it alone. Then the read-only
#                  owner check: the owner's app (io.github.kabrapratik28.thumbfree) keeps its versionCode and
#                  lastUpdateTime, or stays not installed if it was not at the start (nothing here installs it), and
#                  enabled_accessibility_services keeps its exact value. A failed check is counted (fail) and the run
#                  goes on; the script exits nonzero if any failed, if a step stopped the run (exit 1), or if a signal
#                  interrupted it (130 for INT, 143 for TERM, 129 for HUP).
#   begin          The phone is attached; the owner's state is read for the end's comparison, and must hold the owner's
#                  versionCode and lastUpdateTime, or show that the package manager does not list the owner's app. A
#                  bench copy whose accessibility service is on stops the run unchanged, since uninstalling it turns the
#                  service off, unless ALLOW_BENCH_A11Y_OFF=1, which only the phone's owner may ask for: then that entry
#                  gone from enabled_accessibility_services (the rest kept as it was, or "null" or empty if nothing is
#                  left) is the one difference the owner checks accept. Nothing here writes the setting.
#   keep_awake [KEYS [S]]  A loop that sends `input KEYS` (a trackball roll) every S s (25), so the screen stays on
#                  without a changed setting, until the cleanup stops it.
#   build_bench    The bench app (-Pthumbfree.benchApp: <applicationId>.bench) and its test APK; Gradle only assembles
#                  (SKIP_BUILD=1 skips it).
#   check_apks [APK TAPK DIR]  Copies the app and test APKs (BUILT_APK and BUILT_TAPK) to DIR ($OUT/apk) as
#                  bench.apk and bench-test.apk, read-only, and checks the copies, before the first change on the phone:
#                  both name the bench packages, and the test APK's one instrumentation is the AndroidX runner targeting
#                  the bench app. Only checked copies are ever installed.
#   room_for F...  Read-only, before the first change: /data has room for GGUFs F in the bench app's files, the largest
#                  one's temp copy while it is copied, and 512 MB to spare.
#   install_bench [DIR]  Marks the run STARTED and installs exactly the copies in DIR ($OUT/apk) fresh next to the
#                  owner's app (a copy left by an interrupted run goes first), with no engine-env.txt.
#   use_set DIR    Puts the copies checked in DIR in place of the installed ones (adb install -r), so the bench app
#                  keeps its files: one run can measure two builds.
#   push_model F   GGUF F, from the Hugging Face cache or else ~/.cache/thumbfree/models, into the bench app's
#                  files/models (adb push to /data/local/tmp, run-as cp, the temp copy removed), checked against the
#                  catalog's SHA-256 (catalog_sha256).
#   owner_unmoved  The owner's state now is the start's (read-only).
#   awake          The screen is on and no lock screen shows (read-only); nothing here wakes or unlocks a phone.
#   thermal, cool  The thermal status; cool waits (at most COOL_S s, 300) for status 0 and fails if it does not come.
#   whole K V      Stops the script (exit 2) unless knob K's value V is a whole number: knobs reach the phone's shell.

ROOT=$(cd "$(dirname "$0")/.." && pwd) # android/, the Gradle project
OWNER=io.github.kabrapratik28.thumbfree
BENCH=$OWNER.bench
TBENCH=$BENCH.test
RUNNER=$TBENCH/androidx.test.runner.AndroidJUnitRunner
BUILT_APK=${BUILT_APK:-$ROOT/app/build/outputs/apk/debug/app-debug.apk}
BUILT_TAPK=${BUILT_TAPK:-$ROOT/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk}
APK=$OUT/apk/bench.apk # the run's own copies: what is checked is what is installed
TAPK=$OUT/apk/bench-test.apk
: "${JAVA_HOME:=/Applications/Android Studio.app/Contents/jbr/Contents/Home}"; export JAVA_HOME

whole() { printf '%s' "$2" | grep -Eq '^[0-9]{1,5}$' || { echo "$1 must be a whole number, not \"$2\"" >&2; exit 2; }; }
printf '%s' "$RUN" | grep -Eq '^[a-z]+(-[a-z]+)*-[0-9]{14}$' || { echo "RUN \"$RUN\" is not a script's name and time" >&2; exit 2; }
set -f # DEVICE_TEMP's words are globs for the phone's shell: the host must not expand them here
for w in ${DEVICE_TEMP:-}; do
    case $w in
        *..*) echo "DEVICE_TEMP word $w climbs out of its folder" >&2; exit 2 ;;
        *"$RUN"*) ;;
        *) echo "DEVICE_TEMP word $w is not this run's ($RUN)" >&2; exit 2 ;;
    esac
done
set +f
[ -z "${COOL_S+set}" ] || whole COOL_S "$COOL_S"

FAILS=0
KPID=
STARTED= # set just before the run's first change on the phone; until then it has only read it
SET= # the folder of checked copies that is installed
mkdir -p "$OUT/log" "$OUT/apk"
a() { adb -s "$S" "$@" < /dev/null; } # never the script's stdin
say() { echo "[$NAME $(date +%H:%M:%S)] $*"; }
fail() { say "FAILED: $*"; FAILS=$((FAILS + 1)); echo "$*" >> "$OUT/failures.txt"; }
on_stop() { :; } # a script's own processes to stop before the cleanup
# The owner's app and the accessibility services, read-only; any difference between the start and the end fails the run.
# Without version lines, the app reads as not installed only if the package manager answers and does not list it; else
# the line is empty, which begin refuses.
owner_state() {
    owner_app=$(a shell dumpsys package "$OWNER" | tr -d '\r' | grep -E '^ *(versionCode|lastUpdateTime)=' | sed 's/^ *//')
    if [ -z "$owner_app" ]; then
        owner_pkgs=$(a shell pm list packages | tr -d '\r')
        if printf '%s\n' "$owner_pkgs" | grep -qx package:android && ! printf '%s\n' "$owner_pkgs" | grep -qxF "package:$OWNER"
        then owner_app="$OWNER=not installed"; fi
    fi
    printf '%s\n' "$owner_app"
    printf 'enabled_accessibility_services=%s\n' "$(a shell settings get secure enabled_accessibility_services | tr -d '\r')"
}
# State $1 is the start's, or one the owner allowed (owner-allowed-<n>.txt, from begin).
owner_ok() {
    for f in "$OUT/owner-start.txt" "$OUT"/owner-allowed-*.txt; do
        if [ -f "$f" ] && [ "$1" = "$(cat "$f")" ]; then return 0; fi
    done
    return 1
}
owner_unmoved() { owner_ok "$(owner_state)"; }
installed() { a shell pm path "$1" 2> /dev/null | tr -d '\r' | grep -q '^package:'; }
cleanup() {
    rc=$? # the status the run ends with: a signal's 130, or the exit a failed step asked for
    exec 1>&3 2>&4 # to the script's own output, not the redirect of the call a signal interrupted (a take's log)
    trap '' INT TERM HUP
    trap - EXIT
    [ -z "$KPID" ] || kill "$KPID" 2> /dev/null
    on_stop
    if [ -n "$STARTED" ]; then # nothing to undo before it
        for p in "$TBENCH" "$BENCH"; do
            if installed "$p"; then a uninstall "$p" > /dev/null || fail "uninstalling $p"; fi
        done
        for p in "$TBENCH" "$BENCH"; do # checked again: a copy still there fails the run
            if installed "$p"; then fail "$p is still installed"; fi
        done
        a shell "rm -rf /data/local/tmp/$RUN-* ${DEVICE_TEMP:-}" || fail "removing the temp files"
    fi
    if [ -f "$OUT/owner-start.txt" ]; then
        owner_state > "$OUT/owner-end.txt"
        if grep -qxF "$OWNER=not installed" "$OUT/owner-start.txt"; then owner_said="$OWNER is still not installed"
        else owner_said="$OWNER is as it was"; fi
        if cmp -s "$OUT/owner-start.txt" "$OUT/owner-end.txt"; then
            say "owner check: $owner_said, and the accessibility services are as they were"
        elif owner_ok "$(cat "$OUT/owner-end.txt")"; then
            say "owner check: $owner_said, and the accessibility services are as they were but for the bench copy's," \
                "which the run turned off as the owner allowed (ALLOW_BENCH_A11Y_OFF=1)"
        else fail "the owner's app or the accessibility services changed:"; diff "$OUT/owner-start.txt" "$OUT/owner-end.txt"; fi
    fi
    [ -z "$STARTED" ] || a shell input keyevent KEYCODE_HOME || fail "Home"
    if [ "$rc" -ne 0 ] || [ "$FAILS" -gt 0 ]; then
        say "done with exit status $rc and $FAILS failed checks, see $OUT/failures.txt"
        if [ "$rc" -ne 0 ]; then exit "$rc"; fi
        exit 1
    fi
    say "done, summary in $OUT/summary.md"
    exit 0
}
arm() {
    exec 3>&1 4>&2 # the script's own output, for cleanup
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
}
begin() {
    [ "$(a get-state 2> /dev/null)" = device ] || { fail "$S is not attached"; exit 1; }
    owner_state > "$OUT/owner-start.txt"
    # Without the owner's version and update time, or a sure "not installed", there is nothing to compare at the end:
    # the run stops unchanged.
    if ! grep -qxF "$OWNER=not installed" "$OUT/owner-start.txt" &&
        { ! grep -q '^versionCode=' "$OUT/owner-start.txt" || ! grep -q '^lastUpdateTime=' "$OUT/owner-start.txt"; }; then
        mv "$OUT/owner-start.txt" "$OUT/owner-unreadable.txt"
        fail "cannot read the owner's app state (its versionCode and lastUpdateTime, or that it is not installed)"
        exit 1
    fi
    # Uninstalling a bench copy turns its accessibility service off, a setting the run keeps unless the owner allows it.
    a11y=$(sed -n 's/^enabled_accessibility_services=//p' "$OUT/owner-start.txt")
    a11y_rest=$(printf '%s\n' "$a11y" | awk -F: -v b="$BENCH/" '{ for (i = 1; i <= NF; i++) if (index($i, b) != 1)
        out = out (out == "" ? "" : ":") $i; print out }')
    [ "$a11y_rest" != "$a11y" ] || return 0
    if [ "${ALLOW_BENCH_A11Y_OFF:-}" != 1 ]; then
        fail "the bench copy's accessibility service is on, and the run would turn it off (ALLOW_BENCH_A11Y_OFF=1 lets it," \
            "with the phone owner's say-so)"
        exit 1
    fi
    allowed_n=0
    allow() { # the start's state with the accessibility services $1
        allowed_n=$((allowed_n + 1))
        awk -v v="$1" '/^enabled_accessibility_services=/ { $0 = "enabled_accessibility_services=" v } { print }' \
            "$OUT/owner-start.txt" > "$OUT/owner-allowed-$allowed_n.txt"
    }
    if [ -n "$a11y_rest" ]; then allow "$a11y_rest"; else allow null; allow ""; fi # Android writes no entries as either
    say "the bench copy's accessibility service is on; the owner allowed the run to turn it off (ALLOW_BENCH_A11Y_OFF=1)"
}
keep_awake() {
    poke=${1:-trackball roll 0 0} poke_s=${2:-25}
    (while :; do a shell input $poke > /dev/null 2>&1; sleep "$poke_s"; done) &
    KPID=$!
}

build_bench() {
    [ "${SKIP_BUILD:-0}" != 1 ] || return 0
    if ! (cd "$ROOT" && /bin/sh -c './gradlew :app:assembleDebug :app:assembleDebugAndroidTest -Pthumbfree.benchApp -q') \
        > "$OUT/log/build.txt" 2>&1; then
        fail "the build, see $OUT/log/build.txt"
        exit 1
    fi
}
CHECKED= # the folders whose copies check_apks passed, one per line: nothing else is installed
check_apks() {
    set_dir=${3:-$OUT/apk}
    APK=$set_dir/bench.apk TAPK=$set_dir/bench-test.apk
    mkdir -p "$set_dir" && cp "${1:-$BUILT_APK}" "$APK" && cp "${2:-$BUILT_TAPK}" "$TAPK" && chmod a-w "$APK" "$TAPK" ||
        { fail "copying the APKs"; exit 1; }
    AAPT2=$(ls -d "$HOME"/Library/Android/sdk/build-tools/* | tail -1)/aapt2
    [ "$("$AAPT2" dump packagename "$APK")" = "$BENCH" ] || { fail "$APK is not $BENCH (build with -Pthumbfree.benchApp)"; exit 1; }
    [ "$("$AAPT2" dump packagename "$TAPK")" = "$TBENCH" ] || { fail "$TAPK is not $TBENCH"; exit 1; }
    # A test package's name says nothing of what it instruments: its manifest's instrumentation must be the AndroidX
    # runner targeting the bench app, and it must declare no other.
    "$AAPT2" dump xmltree --file AndroidManifest.xml "$TAPK" > "$set_dir/test-manifest.txt" || { fail "reading $TAPK's manifest"; exit 1; }
    TARGETS=$(python3 - "$set_dir/test-manifest.txt" << 'EOF'
import re, sys
found, current = [], None
for line in open(sys.argv[1]):
    if re.match(r"\s*E: ", line):  # an element starts; its attributes follow until the next one
        current = {} if re.match(r"\s*E: instrumentation\b", line) else None
        if current is not None:
            found.append(current)
        continue
    attribute = re.match(r'\s*A: http://schemas.android.com/apk/res/android:(\w+)\([^)]*\)="([^"]*)"', line)
    if attribute and current is not None:
        current[attribute.group(1)] = attribute.group(2)
print(" ".join(f"{i.get('name')}>{i.get('targetPackage')}" for i in found))
EOF
)
    [ "$TARGETS" = "androidx.test.runner.AndroidJUnitRunner>$BENCH" ] ||
        { fail "$TAPK instruments \"$TARGETS\", not androidx.test.runner.AndroidJUnitRunner>$BENCH"; exit 1; }
    CHECKED=$(printf '%s\n%s' "$CHECKED" "$set_dir")
}
checked() { printf '%s\n' "$CHECKED" | grep -qxF "$1" || { fail "$1 holds no checked APKs"; exit 1; }; }
install_bench() {
    SET=${1:-$OUT/apk}
    checked "$SET"
    STARTED=1 # the first change on the phone comes next
    for p in "$TBENCH" "$BENCH"; do # a copy left by an interrupted run goes first, so this one starts clean
        if installed "$p"; then a uninstall "$p" > /dev/null || { fail "removing an old $p"; exit 1; }; fi
    done
    a install -t "$SET/bench.apk" > /dev/null || { fail "installing $BENCH"; exit 1; }
    a install -t "$SET/bench-test.apk" > /dev/null || { fail "installing $TBENCH"; exit 1; }
    ENV=$(a shell "run-as $BENCH sh -c 'if [ -f files/engine-env.txt ]; then cat files/engine-env.txt; else echo absent; fi'" | tr -d '\r')
    say "bench engine env (files/engine-env.txt): $ENV"
    [ "$ENV" = absent ] || fail "the bench app has an engine-env.txt"
}
use_set() {
    [ "$1" != "$SET" ] || return 0
    checked "$1"
    SET=$1
    a install -r -t "$SET/bench.apk" > /dev/null || { fail "installing $SET/bench.apk"; exit 1; }
    a install -r -t "$SET/bench-test.apk" > /dev/null || { fail "installing $SET/bench-test.apk"; exit 1; }
}
# The SHA-256 of each model a phone script may push: core/models/Catalog.kt's.
catalog_sha256() {
    case $1 in
        parakeet-unified-en-0.6b-Q8_0.gguf) echo 4b50b6dd862bf6e346929aaf4f5eaacec003bfa3f56462d6c874b41ef2f38795 ;;
        parakeet-tdt-0.6b-v3-Q8_0.gguf) echo 5859f77944efcd8eafa23a6350731960b2b55b2203df51f319665c807d802cc7 ;;
        canary-180m-flash-Q8_0.gguf) echo e13c7f5d0952b056a027cfffec13e3a3a134d1608babed24f983568f141e297c ;;
        *) return 1 ;;
    esac
}
# The local file of GGUF $1: the Hugging Face cache's, or else ~/.cache/thumbfree/models'.
model_src() {
    for f in "$HOME"/.cache/huggingface/hub/models--handy-computer--*/snapshots/*/"$1" "$HOME/.cache/thumbfree/models/$1"; do
        if [ -f "$f" ]; then realpath "$f"; return 0; fi
    done
    return 1
}
room_for() {
    need=524288 big=0 # kB: the margin, then each model, then the largest model's temp copy
    for m in "$@"; do
        src=$(model_src "$m") || { fail "$m is not in the Hugging Face cache or ~/.cache/thumbfree/models"; exit 1; }
        kb=$(($(wc -c < "$src") / 1024 + 1))
        need=$((need + kb))
        [ "$kb" -le "$big" ] || big=$kb
    done
    need=$((need + big))
    free=$(a shell df -k /data | tr -d '\r' | awk 'NR > 1 { print $4 }' | tail -1)
    printf '%s' "$free" | grep -Eq '^[0-9]+$' || { fail "cannot read the free space of /data"; exit 1; }
    [ "$free" -ge "$need" ] || { fail "/data has $free kB free, and the models need $need kB with the margin"; exit 1; }
    say "/data has $free kB free; the models need $need kB with the margin"
}
push_model() {
    want=$(catalog_sha256 "$1") || { fail "$1 is not a catalog model"; exit 1; }
    src=$(model_src "$1") || { fail "$1 is not in the Hugging Face cache or ~/.cache/thumbfree/models"; exit 1; }
    a push "$src" "/data/local/tmp/$RUN-$1" > /dev/null 2>&1 || { fail "pushing $1"; exit 1; }
    a shell "run-as $BENCH sh -c 'mkdir -p files/models && cp /data/local/tmp/$RUN-$1 files/models/$1'" ||
        { fail "copying $1 into $BENCH"; exit 1; }
    a shell "rm /data/local/tmp/$RUN-$1" || fail "removing the temp copy of $1"
    sum=$(a shell "run-as $BENCH sha256sum files/models/$1" | tr -d '\r' | cut -d' ' -f1)
    [ "$sum" = "$want" ] || { fail "$1 on the phone has SHA-256 $sum, not the catalog's"; exit 1; }
}

awake() { # grep runs on the phone, so the activity dump of the owner's other apps never leaves it
    a shell "dumpsys power 2> /dev/null | grep -q 'mWakefulness=Awake' &&
        dumpsys activity activities 2> /dev/null | grep -q 'mKeyguardShowing=false'"
}
thermal() { a shell dumpsys thermalservice 2> /dev/null | sed -n 's/^Thermal Status: //p' | head -1 | tr -d '\r'; }
# Waits (at most COOL_S s) for thermal status 0; fails if the phone is still warmer or its status cannot be read.
cool() {
    i=0
    while [ "$(thermal)" != 0 ] && [ $i -lt $((${COOL_S:-300} / 5)) ]; do sleep 5; i=$((i + 1)); done
    [ "$(thermal)" = 0 ]
}
