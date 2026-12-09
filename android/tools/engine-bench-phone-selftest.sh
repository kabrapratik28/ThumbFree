#!/bin/sh
# Engine bench on a phone: proves android/tools/engine-bench-phone.sh's safety, first on the host with stubs, then on an
# emulator (never the owner's phone; it refuses a device that is not one, since step 3 reinstalls the app it stands in
# for the owner's):
#   0. On the host, no device: stubs for adb (logging every call), aapt2 and dexdump play a phone with the owner's app.
#      An exported DEVICE_TEMP reaches no adb call of the engine bench or of live-phone-check.sh, whose cleanups remove
#      only their own files; phone-safety.sh refuses a DEVICE_TEMP word that is not the run's; a knob that is not a
#      whole number, a used OUT, an owner's app whose state cannot be read, a bench copy whose accessibility service is
#      on, a lack of room and two APK folders whose EngineBenchTest differs each stop the run before anything is
#      installed; a bench copy still installed after the cleanup fails the run; the engine bench presses Scroll Lock and
#      stops once the run ends. A whole stubbed run of two configs in two APK folders runs every command with its own
#      config's APKs; with the owner's app not installed it passes the owner check, and an owner's app that appears
#      mid-run stops it. With ALLOW_BENCH_A11Y_OFF=1, the bench copy's accessibility entry gone is the one change a run
#      passes with; any other change to the setting still stops it.
#   1. android/tools/engine-bench-phone-summary.py --self-test: a missing TSV, a speed run short of a clip and a short
#      accuracy pass are no table.
#   2. A test APK named for the bench app but instrumenting the owner's (-Pthumbfree.wrongTargetFixture) makes the bench
#      exit nonzero before any change on the device: its packages, the owner's state and the accessibility services are
#      the same before and after.
#   3. A moved owner's app: the stand-in owner's app (the regular app, which must be installed) reinstalled from its own
#      APK while a QUICK run of two configs in two APK folders measures fails the run, and the bench packages and temp
#      files are still removed.
#   4. SIGINT, sent to the run's process group as Ctrl-C in its terminal would be (so the adb call in flight dies too),
#      while a QUICK run pushes a model, and again inside a test command (EngineBenchTest#remote of the second of two
#      APK folders, with :engine up): each exits 130, uninstalls both bench APKs, leaves no temp file in /data/local/tmp
#      and no bench process, and leaves the device as it was.
#
#   android/tools/engine-bench-phone-selftest.sh SERIAL      (steps 0 to 4: an emulator, under its lock)
#   android/tools/engine-bench-phone-selftest.sh --host      (step 0 alone: any computer)
#
# It builds three times (the fixture, then the bench app for runs 2 to 4, then the regular app back) and removes what it
# made: its temp folder, and on the device whatever the bench's own cleanup handles. The runs measure Canary 180M Flash,
# the smallest catalog model, and the push that is interrupted is Parakeet Unified's, the largest, which needs about
# 1.9 GB free on the emulator's /data (the bench's room check counts the model, its temp copy and 512 MB); both come
# from the Hugging Face cache or ~/.cache/thumbfree/models.
set -u
S=${1:?usage: android/tools/engine-bench-phone-selftest.sh SERIAL, or --host}
a() { adb -s "$S" "$@" < /dev/null; }
ROOT=$(cd "$(dirname "$0")/.." && pwd) # android/, the Gradle project
TMP=$(mktemp -d /tmp/engine-bench-selftest.XXXXXX)
OWNER=io.github.kabrapratik28.thumbfree
CONFIG=canary=canary-180m-flash-Q8_0.gguf:en
: "${JAVA_HOME:=/Applications/Android Studio.app/Contents/jbr/Contents/Home}"; export JAVA_HOME
FAILS=0
fail() { echo "[selftest] FAILED: $*"; FAILS=$((FAILS + 1)); }
say() { echo "[selftest] $*"; }
state() { # the device's packages, the owner's version and update time, the accessibility services: read only
    a shell pm list packages | tr -d '\r' | sort
    a shell dumpsys package "$OWNER" | tr -d '\r' | grep -E '^ *(versionCode|lastUpdateTime)='
    a shell settings get secure enabled_accessibility_services | tr -d '\r'
}
leftovers() { # what a run must not leave: bench packages, bench processes, temp files
    a shell pm list packages | tr -d '\r' | grep "thumbfree.bench"
    a shell "pidof $OWNER.bench $OWNER.bench:engine" | tr -d '\r'
    a shell "ls /data/local/tmp" | tr -d '\r' | grep "^engine-bench-"
}
build() { (cd "$ROOT" && /bin/sh -c "./gradlew :app:assembleDebug :app:assembleDebugAndroidTest -q $*") > "$TMP/build.txt" 2>&1; }
# Starts a QUICK run of configs $4... in its own process group, waits for $1 in its output (at most 300 s), and sends
# the group SIGINT $2 s later; the run's output is $TMP/$3.txt, and rc its exit status.
interrupt() {
    wait_for=$1 delay=$2 log=$3
    shift 3
    set -m # the run gets its own process group, and does not start with SIGINT ignored as a script's background job does
    BENCH_APK="$TMP/bench.apk" BENCH_TEST_APK="$TMP/bench-test.apk" SKIP_BUILD=1 OUT="$TMP/$log" QUICK=1 \
        "$ROOT/tools/engine-bench-phone.sh" "$S" "$@" > "$TMP/$log.txt" 2>&1 &
    pid=$!
    i=0
    while ! grep -q -- "$wait_for" "$TMP/$log.txt" 2> /dev/null && [ $i -lt 300 ]; do sleep 1; i=$((i + 1)); done
    grep -q -- "$wait_for" "$TMP/$log.txt" || fail "$log: the run never reached \"$wait_for\""
    sleep "$delay"
    kill -INT "-$pid"
    wait "$pid"
    rc=$?
    set +m
}
trap 'rm -rf "$TMP"' EXIT

# 0. The host checks, with stubs for adb and aapt2 in place of a phone.
host_checks() {
    H=$TMP/host
    mkdir -p "$H/bin" "$H/home/Library/Android/sdk/build-tools/0" "$H/home/.cache/thumbfree/models" "$H/used"
    cat > "$H/bin/adb" << 'EOF'
#!/bin/sh
# The adb stub: logs the call, and answers as a phone with the owner's app, no bench copy and room to spare.
# STUB_OWNER=absent: the owner's app is not installed; =appears: not installed for its first 2 reads, then installed.
# STUB_FULL=1: the models' SHA-256s, 11 clips, thermal status 0 and passing tests, so a whole run goes through.
# STUB_BENCH_A11Y=1: the bench copy's accessibility service is on until the run's first install, then the setting reads
# STUB_A11Y_AFTER (null), as Android's removal of an uninstalled package's entry leaves it.
printf '%s\n' "$*" | tr '\n' ' ' | sed 's/ $//' >> "$STUB_LOG" && echo >> "$STUB_LOG" # one line per call
[ "$1" = -s ] && shift 2
case "$*" in
    get-state) echo device ;;
    "shell dumpsys package io.github.kabrapratik28.thumbfree")
        echo x >> "$STUB_LOG.owner"
        if [ -n "${STUB_NO_OWNER:-}" ]; then :
        elif [ "${STUB_OWNER:-}" = absent ] || { [ "${STUB_OWNER:-}" = appears ] && [ "$(wc -l < "$STUB_LOG.owner")" -le 2 ]; }
        then echo "Unable to find package: io.github.kabrapratik28.thumbfree"
        else printf '    versionCode=5 minSdk=33 targetSdk=37\n    lastUpdateTime=2026-01-01 00:00:00\n'; fi ;;
    "shell pm list packages") [ -z "${STUB_OWNER:-}" ] || printf 'package:android\npackage:com.android.settings\n' ;;
    "shell settings get secure enabled_accessibility_services")
        if [ -z "${STUB_BENCH_A11Y:-}" ]; then echo null
        elif grep -q ' install ' "$STUB_LOG"; then echo "${STUB_A11Y_AFTER:-null}"
        else echo io.github.kabrapratik28.thumbfree.bench/io.github.kabrapratik28.thumbfree.a11y.DictationAccessibilityService; fi ;;
    "shell pm path io.github.kabrapratik28.thumbfree.bench"*) [ -z "${STUB_STUCK:-}" ] || echo package:/data/app/base.apk ;;
    "shell df -k /data") printf 'Filesystem 1K-blocks Used Available Use%% Mounted on\n/dev/dm 9000000 1000000 %s 12%% /data\n' \
        "${STUB_FREE_KB:-8000000}" ;;
    "shell run-as io.github.kabrapratik28.thumbfree.bench sha256sum files/models/canary-180m-flash-Q8_0.gguf")
        [ -z "${STUB_FULL:-}" ] || echo "e13c7f5d0952b056a027cfffec13e3a3a134d1608babed24f983568f141e297c  files/models/x" ;;
    "shell run-as io.github.kabrapratik28.thumbfree.bench ls files/bench/public")
        [ -z "${STUB_FULL:-}" ] || for i in 1 2 3 4 5 6 7 8 9 10 11; do echo "$i.wav"; done ;;
    "shell dumpsys thermalservice") [ -z "${STUB_FULL:-}" ] || echo "Thermal Status: 0" ;;
    "shell am instrument"*) [ -z "${STUB_FULL:-}" ] || echo "OK (1 test)" ;;
    *files/engine-env.txt*) echo absent ;;
esac
exit 0
EOF
    cat > "$H/home/Library/Android/sdk/build-tools/0/dexdump" << 'EOF'
#!/bin/sh
# The dexdump stub: one EngineBenchTest class, whose code is the dex file's text.
printf "Processing '%s'...\nClass #0            -\n  Class descriptor  : 'Lio/github/kabrapratik28/thumbfree/bench/EngineBenchTest;'\n%s\n" \
    "$2" "$(cat "$2")"
EOF
    cat > "$H/home/Library/Android/sdk/build-tools/0/aapt2" << 'EOF'
#!/bin/sh
# The aapt2 stub: the two bench package names, and a manifest whose one instrumentation targets the bench app.
case "$1 $2" in
    "dump packagename")
        case ${3##*/} in *test*) echo io.github.kabrapratik28.thumbfree.bench.test ;; *) echo io.github.kabrapratik28.thumbfree.bench ;; esac ;;
    "dump xmltree") printf '%s\n' '  E: instrumentation (line=9)' \
        '    A: http://schemas.android.com/apk/res/android:name(0x01010003)="androidx.test.runner.AndroidJUnitRunner"' \
        '    A: http://schemas.android.com/apk/res/android:targetPackage(0x01010021)="io.github.kabrapratik28.thumbfree.bench"' ;;
esac
EOF
    chmod +x "$H/bin/adb" "$H/home/Library/Android/sdk/build-tools/0/aapt2" "$H/home/Library/Android/sdk/build-tools/0/dexdump"
    # APKs: zips whose classes.dex is a line of text, the code the dexdump stub shows. Folders one and two hold the same
    # test code, folder other a different one.
    apk() { mkdir -p "$H/dex" && printf '%s\n' "$2" > "$H/dex/classes.dex" && rm -f "$1" && (cd "$H/dex" && zip -q "$1" classes.dex); }
    apk "$H/bench.apk" app
    apk "$H/bench-test.apk" test-code
    for d in one two other; do mkdir -p "$H/$d"; apk "$H/$d/app-debug.apk" "app $d"; done
    apk "$H/one/app-debug-androidTest.apk" test-code
    apk "$H/two/app-debug-androidTest.apk" test-code
    apk "$H/other/app-debug-androidTest.apk" other-test-code
    echo stub > "$H/used/old-run.txt"
    for m in canary-180m-flash-Q8_0.gguf parakeet-unified-en-0.6b-Q8_0.gguf; do echo stub > "$H/home/.cache/thumbfree/models/$m"; done
    # Runs command "$@" (variables first) against the stubs, its OUT $H/$1, its adb calls in $H/$1.log; sets rc.
    stub() {
        run=$1
        shift
        : > "$H/$run.log"
        env PATH="$H/bin:$PATH" HOME="$H/home" STUB_LOG="$H/$run.log" SKIP_BUILD=1 QUICK=1 OUT="$H/$run" \
            BENCH_APK="$H/bench.apk" BENCH_TEST_APK="$H/bench-test.apk" LIVE_APK="$H/bench.apk" LIVE_TEST_APK="$H/bench-test.apk" \
            "$@" > "$H/$run.txt" 2>&1
        rc=$?
    }
    bench=$ROOT/tools/engine-bench-phone.sh
    # An exported DEVICE_TEMP, which the stubbed run's model check (its SHA-256) stops after the install, so the cleanup runs.
    stub temp DEVICE_TEMP='/sdcard/DCIM /sdcard/Download' "$bench" stub-serial "$CONFIG"
    [ "$rc" = 1 ] || fail "host: the stubbed engine bench exited $rc, not 1"
    grep -q '^-s stub-serial shell rm -rf /data/local/tmp/engine-bench-[0-9]*-\* *$' "$H/temp.log" ||
        fail "host: the engine bench's cleanup did not remove exactly its own files"
    ! grep -q sdcard "$H/temp.log" || fail "host: an exported DEVICE_TEMP reached the engine bench's adb calls"
    ! grep -v '^-s stub-serial ' "$H/temp.log" | grep -q . || fail "host: an adb call did not name the serial"
    grep -q 'shell input keyevent KEYCODE_SCROLL_LOCK KEYCODE_SCROLL_LOCK$' "$H/temp.log" || fail "host: no Scroll Lock press"
    calls=$(wc -l < "$H/temp.log")
    sleep 16 # longer than the presses' 15 s
    [ "$(wc -l < "$H/temp.log")" = "$calls" ] || fail "host: the Scroll Lock presses went on after the cleanup"
    stub live DEVICE_TEMP='/sdcard/DCIM' "$ROOT/tools/live-phone-check.sh" stub-serial
    [ "$rc" = 1 ] || fail "host: the stubbed live check exited $rc, not 1"
    grep -q '^-s stub-serial shell rm -rf /data/local/tmp/live-check-[0-9]*-\* /data/misc/perfetto-traces/live-check-[0-9]*-\* /data/misc/perfetto-configs/live-check-[0-9]*\.pbtxt$' \
        "$H/live.log" || fail "host: the live check's cleanup did not remove exactly its own files"
    ! grep -q sdcard "$H/live.log" || fail "host: an exported DEVICE_TEMP reached live-phone-check.sh's adb calls"
    # phone-safety.sh itself, sourced with a DEVICE_TEMP word that is not the run's.
    for bad in /sdcard/DCIM '/data/local/tmp/engine-bench-20260101000000/../../../sdcard'; do
        : > "$H/helper.log"
        env PATH="$H/bin:$PATH" STUB_LOG="$H/helper.log" DEVICE_TEMP="$bad" \
            sh -c 'S=stub-serial NAME=t OUT=$1 RUN=engine-bench-20260101000000; . "$2"' _ "$H/helper" "$ROOT/tools/phone-safety.sh" \
            > "$H/helper.txt" 2>&1
        rc=$?
        [ "$rc" = 2 ] || fail "host: phone-safety.sh took DEVICE_TEMP=$bad (exit $rc)"
        [ ! -s "$H/helper.log" ] || fail "host: DEVICE_TEMP=$bad reached adb"
    done
    # Knobs, a used OUT, an unreadable owner's app, no room, a bench copy that stays.
    i=0
    for knob in 'RUNS=2;reboot' 'THREADS=4 -e x' COOL_S=x ROUNDS=0; do
        i=$((i + 1))
        stub "knob$i" "$knob" "$bench" stub-serial "$CONFIG"
        [ "$rc" = 2 ] || fail "host: $knob was taken (exit $rc)"
        [ ! -s "$H/knob$i.log" ] || fail "host: $knob reached adb"
    done
    stub used "$bench" stub-serial "$CONFIG"
    [ "$rc" = 2 ] && [ ! -s "$H/used.log" ] || fail "host: a used OUT was taken (exit $rc)"
    stub owner STUB_NO_OWNER=1 "$bench" stub-serial "$CONFIG"
    [ "$rc" = 1 ] && grep -q "cannot read the owner's app state" "$H/owner.txt" || fail "host: an unreadable owner's app was taken"
    ! grep -q ' install ' "$H/owner.log" || fail "host: the run installed without the owner's state"
    stub room STUB_FREE_KB=1000 "$bench" stub-serial "$CONFIG"
    [ "$rc" = 1 ] && grep -q "kB free, and the models need" "$H/room.txt" || fail "host: a full /data was taken"
    ! grep -q ' install ' "$H/room.log" || fail "host: the run installed without room"
    stub stuck STUB_STUCK=1 "$bench" stub-serial "$CONFIG"
    [ "$rc" -ne 0 ] && grep -q "io.github.kabrapratik28.thumbfree.bench is still installed" "$H/stuck.txt" ||
        fail "host: a bench copy still installed after the cleanup passed"
    stub a11y STUB_BENCH_A11Y=1 "$bench" stub-serial "$CONFIG"
    [ "$rc" = 1 ] && grep -q "the bench copy's accessibility service is on" "$H/a11y.txt" ||
        fail "host: a bench copy with its accessibility service on was taken"
    ! grep -q ' install ' "$H/a11y.log" || fail "host: the run installed with the bench copy's accessibility service on"
    # Two APK folders: different EngineBenchTest code stops the run before any install; the same code runs each command
    # with its own config's APKs.
    stub differ "$bench" stub-serial "a@$H/one=canary-180m-flash-Q8_0.gguf:en" "b@$H/other=canary-180m-flash-Q8_0.gguf:en"
    [ "$rc" = 1 ] && grep -q "EngineBenchTest is not that of the first config's APKs" "$H/differ.txt" ||
        fail "host: two APK folders with different EngineBenchTest code were taken"
    ! grep -q ' install ' "$H/differ.log" || fail "host: the run installed APKs whose EngineBenchTest differs"
    two() { # a whole stubbed run, $1 its name, then its variables: configs a and b in folders one and two
        run=$1
        shift
        stub "$run" STUB_FULL=1 "$@" "$bench" stub-serial "a@$H/one=canary-180m-flash-Q8_0.gguf:en" \
            "b@$H/two=canary-180m-flash-Q8_0.gguf:en"
    }
    two absent STUB_OWNER=absent
    # The summary of stub data fails, and nothing else: the owner check passed, with the app still not installed.
    [ "$rc" = 1 ] && [ "$(cat "$H/absent/failures.txt")" = "the summary (see summary.md)" ] ||
        fail "host: the run with the owner's app not installed exited $rc: $(cat "$H/absent/failures.txt")"
    grep -q "owner check: io.github.kabrapratik28.thumbfree is still not installed" "$H/absent.txt" ||
        fail "host: the run with the owner's app not installed did not pass the owner check"
    ! grep -v '^-s stub-serial ' "$H/absent.log" | grep -q . || fail "host: an adb call did not name the serial"
    # Each test command runs with its config's copies: the last install before it is from the config's folder.
    awk -v one="$H/absent/apk/1/" -v two="$H/absent/apk/2/" '
        / install / { set = index($0, one) ? "a" : index($0, two) ? "b" : "?"; if (set == "?") bad = bad " " $0 }
        / am instrument / { n++; match($0, /-e model [^ ]+ -e lang [^ ]+ -e out [^ ]+ -e tag [ab]/)
            if (substr($0, RSTART + RLENGTH - 1, 1) != set) bad = bad " command " n " ran with " set "'"'"'s APKs" }
        END { if (n != 6 || bad != "") { print n " commands" bad; exit 1 } }' "$H/absent.log" > "$H/absent.order" ||
        fail "host: the two folders' commands did not each run with their own APKs: $(cat "$H/absent.order")"
    two appears STUB_OWNER=appears
    [ "$rc" = 1 ] && grep -q "the owner's app or the accessibility services changed during the run" "$H/appears.txt" ||
        fail "host: an owner's app that appeared mid-run did not stop it"
    grep -q '^< io.github.kabrapratik28.thumbfree=not installed' "$H/appears.txt" ||
        fail "host: the end check did not show the owner's app appearing"
    # The owner allows the run to turn the bench copy's accessibility service off: that change passes, no other does.
    two allowed STUB_OWNER=absent STUB_BENCH_A11Y=1 ALLOW_BENCH_A11Y_OFF=1
    [ "$rc" = 1 ] && [ "$(cat "$H/allowed/failures.txt")" = "the summary (see summary.md)" ] &&
        grep -q "which the run turned off as the owner allowed" "$H/allowed.txt" ||
        fail "host: the bench copy's accessibility entry gone, as the owner allowed, failed the run: $(cat "$H/allowed/failures.txt")"
    two changed STUB_OWNER=absent STUB_BENCH_A11Y=1 ALLOW_BENCH_A11Y_OFF=1 STUB_A11Y_AFTER=com.example/.Other
    [ "$rc" = 1 ] && grep -q "the owner's app or the accessibility services changed during the run" "$H/changed.txt" ||
        fail "host: another change to the accessibility services passed with ALLOW_BENCH_A11Y_OFF=1"
    say "host checks: $FAILS failure(s) so far"
}
host_checks
if [ "$S" = --host ]; then
    [ "$FAILS" = 0 ]
    exit
fi
[ "$(a shell getprop ro.boot.qemu | tr -d '\r')" = 1 ] || [ "$(a shell getprop ro.kernel.qemu | tr -d '\r')" = 1 ] ||
    { echo "[selftest] $S is not an emulator; this self-test only runs on one" >&2; exit 2; }
a shell pm path "$OWNER" > /dev/null 2>&1 || { echo "[selftest] install the regular app first, the owner's stand-in" >&2; exit 2; }

# 1. The summary's fail-closed exits.
python3 -B "$ROOT/tools/engine-bench-phone-summary.py" --self-test > "$TMP/summary.txt" 2>&1 ||
    fail "summary self-test: $(tail -1 "$TMP/summary.txt")"

# 2. The wrong-target fixture: the bench app, and a test APK named .bench.test that instruments the owner's app.
build -Pthumbfree.wrongTargetFixture || { fail "building the fixture"; exit 1; }
cp "$ROOT/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk" "$TMP/wrong-target-test.apk"
build -Pthumbfree.benchApp || { fail "building the bench app"; exit 1; }
cp "$ROOT/app/build/outputs/apk/debug/app-debug.apk" "$TMP/bench.apk"
cp "$ROOT/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk" "$TMP/bench-test.apk"
for d in set1 set2; do # two APK folders with the same pair: each swap between them is a real adb install -r
    mkdir -p "$TMP/$d" && cp "$TMP/bench.apk" "$TMP/$d/app-debug.apk" && cp "$TMP/bench-test.apk" "$TMP/$d/app-debug-androidTest.apk"
done
TWO="canary@$TMP/set1=canary-180m-flash-Q8_0.gguf:en canary2@$TMP/set2=canary-180m-flash-Q8_0.gguf:en"
state > "$TMP/before.txt"
BENCH_APK="$TMP/bench.apk" BENCH_TEST_APK="$TMP/wrong-target-test.apk" SKIP_BUILD=1 OUT="$TMP/wrong" QUICK=1 \
    "$ROOT/tools/engine-bench-phone.sh" "$S" "$CONFIG" > "$TMP/wrong.txt" 2>&1
rc=$?
state > "$TMP/after.txt"
[ "$rc" -ne 0 ] || fail "the wrong-target run exited 0"
grep -q "instruments" "$TMP/wrong.txt" || fail "the wrong-target run did not stop at the instrumentation check"
cmp -s "$TMP/before.txt" "$TMP/after.txt" || { fail "the wrong-target run changed the device"; diff "$TMP/before.txt" "$TMP/after.txt"; }
say "wrong target: exit $rc; the bench said:"
sed 's/^/    /' "$TMP/wrong.txt"

# 3. The owner's stand-in reinstalled from its own APK (same signature, its data kept) while the run measures.
apk=$(a shell pm path "$OWNER" | tr -d '\r' | sed -n 's/^package://p' | grep 'base.apk$' | head -1)
a pull "$apk" "$TMP/owner.apk" > /dev/null 2>&1 || { fail "pulling the stand-in's APK"; exit 1; }
before=$(a shell dumpsys package "$OWNER" | tr -d '\r' | grep -E '^ *lastUpdateTime=')
OUT="$TMP/moved" QUICK=1 "$ROOT/tools/engine-bench-phone.sh" "$S" $TWO > "$TMP/moved.txt" 2>&1 &
pid=$!
i=0
while ! grep -q -- "speed canary-r1 (thermal" "$TMP/moved.txt" 2> /dev/null && [ $i -lt 300 ]; do sleep 1; i=$((i + 1)); done
sleep 1 # into the first speed command; the check before the next command, after the swap to set2, sees the move
a install -r -t "$TMP/owner.apk" > /dev/null || fail "reinstalling the stand-in"
wait "$pid"
rc=$?
after=$(a shell dumpsys package "$OWNER" | tr -d '\r' | grep -E '^ *lastUpdateTime=')
[ "$before" != "$after" ] || fail "the stand-in's lastUpdateTime did not move ($before)"
[ "$rc" -ne 0 ] || fail "the run with a moved owner's app exited 0"
grep -q "the owner's app or the accessibility services changed" "$TMP/moved.txt" || fail "the run did not see the owner's app move"
[ -z "$(leftovers)" ] || fail "the moved run left: $(leftovers | tr '\n' ' ')"
say "moved owner's app ($before to $after): exit $rc; the bench said:"
sed 's/^/    /' "$TMP/moved.txt"

# 4. SIGINT while a model is pushed (Parakeet Unified, the largest, for the longest push), then while the engine runs.
for tag in push measure; do
    state > "$TMP/before.txt"
    if [ $tag = push ]; then interrupt "pushing parakeet" 0 int-push "unified=parakeet-unified-en-0.6b-Q8_0.gguf:en"
    else interrupt "remote canary2-r1 (thermal" 3 int-measure $TWO; fi # 2 s between calls: it lasts over 10 s
    state > "$TMP/after.txt"
    [ "$rc" = 130 ] || fail "the run interrupted at $tag exited $rc, not 130"
    grep -q "owner check: .* as they were" "$TMP/int-$tag.txt" || fail "the run interrupted at $tag: no passed owner check"
    [ -z "$(leftovers)" ] || fail "the run interrupted at $tag left: $(leftovers | tr '\n' ' ')"
    cmp -s "$TMP/before.txt" "$TMP/after.txt" || { fail "the run interrupted at $tag changed the device"; diff "$TMP/before.txt" "$TMP/after.txt"; }
    if [ $tag = measure ]; then # where the signal landed: inside the remote command, with :engine up, if its log has no OK
        if grep -q "OK (1 test)" "$TMP/int-measure/log/remote-canary2-r1.txt" 2> /dev/null; then
            fail "the signal landed after the remote command, not inside it"
        else say "the signal landed inside the remote command (am instrument, :engine up)"; fi
    fi
    say "interrupted at $tag: exit $rc; the bench said:"
    sed 's/^/    /' "$TMP/int-$tag.txt"
done

build || fail "building the regular app back"
say "$FAILS failure(s)"
[ "$FAILS" = 0 ]
