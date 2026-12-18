#!/usr/bin/env bash
# Black-box tests for scripts/restore-root.sh using tests/mock_adb/mock_adb.sh.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$ROOT/scripts/restore-root.sh"
MOCK="$ROOT/tests/mock_adb/mock_adb.sh"
TMP="$ROOT/.test-tmp/restore-sh"
rm -rf "$TMP"
mkdir -p "$TMP"
chmod +x "$MOCK" 2>/dev/null || true

PASS=0
FAIL=0
check() {
    local name="$1"; shift
    if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $name"; fi
}

# run_case <name> <scenario> <serial|""> <wait_seconds> [extra env assignments...]
run_case() {
    local name=$1 scenario=$2 serial=$3 wait=$4
    shift 4
    local state="$TMP/$name"
    mkdir -p "$state"
    local out="$state/out.txt"
    local rc=0
    (
        unset SERIAL ADB DIR MANAGER WAIT_SECONDS CPU_WAIT_SECONDS
        export MOCK_ADB_SCENARIO="$scenario" MOCK_ADB_STATE="$state"
        export ADB="$MOCK" WAIT_SECONDS="$wait"
        [ -n "$serial" ] && export SERIAL="$serial"
        for kv in "$@"; do export "$kv"; done
        bash "$SCRIPT" >"$out" 2>&1
    ) || rc=$?
    echo "$rc" > "$state/rc"
}

last_call() { cat "$TMP/$1/calls.log" 2>/dev/null; }
out_of() { cat "$TMP/$1/out.txt" 2>/dev/null; }
rc_of() { cat "$TMP/$1/rc" 2>/dev/null; }
perf_of() { cat "$TMP/$1/perf_harden" 2>/dev/null; }

# --- success (auto single device) ---
run_case success success MOCK01 30
check "success rc=0" [ "$(rc_of success)" = "0" ]
check "success output mentions session root ready" grep -q "session root ready" "$TMP/success/out.txt"
check "success sets perf_harden 0" grep -q "setprop security.perf_harden 0" "$TMP/success/calls.log"
check "success restores perf_harden 1" grep -q "setprop security.perf_harden 1" "$TMP/success/calls.log"
check "success final perf state 1" [ "$(perf_of success)" = "1" ]

# --- already rooted ---
run_case already_rooted already_rooted MOCK01 30
check "already_rooted rc=0" [ "$(rc_of already_rooted)" = "0" ]
check "already_rooted skips setprop" bash -c "! grep -q 'setprop security.perf_harden 0' '$TMP/already_rooted/calls.log'"
check "already_rooted output" grep -q "already active" "$TMP/already_rooted/out.txt"

# --- identity gate ---
for c in wrong_model wrong_kernel wrong_fingerprint; do
    run_case "$c" "$c" MOCK01 30
    check "$c rc!=0" [ "$(rc_of "$c")" != "0" ]
    check "$c no setprop" bash -c "! grep -q 'setprop security.perf_harden 0' '$TMP/$c/calls.log'"
    check "$c no lsprivilege launch" bash -c "! grep -q 'lsprivilege' '$TMP/$c/calls.log'"
    check "$c unsupported message" grep -q "unsupported device/build" "$TMP/$c/out.txt"
done

# --- device selection ---
run_case multi_device multi_device "" 30
check "multi_device rc!=0" [ "$(rc_of multi_device)" != "0" ]
check "multi_device message" grep -q "exactly one device" "$TMP/multi_device/out.txt"
check "multi_device no setprop" bash -c "! grep -q 'setprop security.perf_harden' '$TMP/multi_device/calls.log'"

run_case none_device none_device "" 30
check "none_device rc!=0" [ "$(rc_of none_device)" != "0" ]
check "none_device message" grep -q "exactly one device" "$TMP/none_device/out.txt"
check "none_device no setprop" bash -c "! grep -q 'setprop security.perf_harden' '$TMP/none_device/calls.log'"

# --- CRLF-terminated `adb devices` output (WSL/Windows adb) ---
run_case crlf_devices crlf_devices "" 30
check "crlf_devices rc=0" [ "$(rc_of crlf_devices)" = "0" ]
check "crlf_devices auto-selected" grep -q "auto-selected device MOCK01" "$TMP/crlf_devices/out.txt"

# --- missing staged file ---
run_case missing_file missing_file MOCK01 30
check "missing_file rc!=0" [ "$(rc_of missing_file)" != "0" ]
check "missing_file hints setup-device" grep -q "setup-device" "$TMP/missing_file/out.txt"
check "missing_file no setprop" bash -c "! grep -q 'setprop security.perf_harden' '$TMP/missing_file/calls.log'"

# --- timeout restores perf_harden ---
run_case timeout timeout MOCK01 2
check "timeout rc!=0" [ "$(rc_of timeout)" != "0" ]
check "timeout restores perf_harden 1" grep -q "setprop security.perf_harden 1" "$TMP/timeout/calls.log"
check "timeout final perf state 1" [ "$(perf_of timeout)" = "1" ]

# --- paranoid did not change ---
run_case no_paranoid_change no_paranoid_change MOCK01 2
check "no_paranoid_change rc!=0" [ "$(rc_of no_paranoid_change)" != "0" ]
check "no_paranoid_change restores perf_harden 1" grep -q "setprop security.perf_harden 1" "$TMP/no_paranoid_change/calls.log"
check "no_paranoid_change final perf state 1" [ "$(perf_of no_paranoid_change)" = "1" ]

# --- required CPUs (4/5) not yet in affinity mask after boot ---
run_case cpus_late cpus_late MOCK01 30
check "cpus_late rc=0" [ "$(rc_of cpus_late)" = "0" ]
check "cpus_late output waits" grep -q "CPUs 4/5 available" "$TMP/cpus_late/out.txt"
check "cpus_late queries taskset" grep -q "taskset -p" "$TMP/cpus_late/calls.log"
check "cpus_late final perf state 1" [ "$(perf_of cpus_late)" = "1" ]

run_case cpus_missing cpus_missing MOCK01 30 "CPU_WAIT_SECONDS=2"
check "cpus_missing rc!=0" [ "$(rc_of cpus_missing)" != "0" ]
check "cpus_missing message" grep -q "not in allowed cpuset" "$TMP/cpus_missing/out.txt"
check "cpus_missing no setprop" bash -c "! grep -q 'setprop security.perf_harden' '$TMP/cpus_missing/calls.log'"

# --- missing adb ---
state="$TMP/bad_adb"; mkdir -p "$state"
rc=0
( unset SERIAL; export MOCK_ADB_SCENARIO=success MOCK_ADB_STATE="$state" ADB="$TMP/no-such-adb" WAIT_SECONDS=2; bash "$SCRIPT" >"$state/out.txt" 2>&1 ) || rc=$?
check "bad_adb rc!=0" [ "$rc" != "0" ]
check "bad_adb message" grep -q "adb not found" "$state/out.txt"

# --- syntax ---
check "bash -n restore-root.sh" bash -n "$SCRIPT"

echo "restore-root.sh tests: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = "0" ]
