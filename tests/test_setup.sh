#!/usr/bin/env bash
# Black-box tests for scripts/setup-device.sh using tests/mock_adb/mock_adb.sh.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$ROOT/scripts/setup-device.sh"
MOCK="$ROOT/tests/mock_adb/mock_adb.sh"
TMP="$ROOT/.test-tmp/setup-sh"
rm -rf "$TMP"
mkdir -p "$TMP/fixtures"
chmod +x "$MOCK" 2>/dev/null || true

make_fixture() {
    local out=$1 missing=${2:-}
    python -I - "$out" "$missing" <<'PY'
import sys, zipfile
out, missing = sys.argv[1], sys.argv[2]
entries = [
    "lib/arm64-v8a/libmagisk.so", "lib/arm64-v8a/libbusybox.so",
    "lib/arm64-v8a/libmagiskboot.so", "lib/arm64-v8a/libmagiskinit.so",
    "lib/arm64-v8a/libmagiskpolicy.so",
    "assets/util_functions.sh", "assets/boot_patch.sh", "assets/addon.d.sh",
]
with zipfile.ZipFile(out, "w") as z:
    for e in entries:
        if e == missing:
            continue
        z.writestr(e, b"#!/bin/sh\necho mock " + e.encode() + b"\n")
PY
}
make_fixture "$TMP/fixtures/Magisk v31.1.apk"
make_fixture "$TMP/fixtures/Magisk-missing.apk" "lib/arm64-v8a/libmagisk.so"

PASS=0
FAIL=0
check() {
    local name="$1"; shift
    if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $name"; fi
}

run_case() {
    local name=$1 scenario=$2 serial=$3
    shift 3
    local state="$TMP/$name"
    mkdir -p "$state/tmpdir"
    local rc=0
    (
        unset SERIAL ADB DIR MANAGER MAGISK_APK MOCK_ADB_PULL_FIXTURE TMPDIR
        export MOCK_ADB_SCENARIO="$scenario" MOCK_ADB_STATE="$state" ADB="$MOCK"
        export TMPDIR="$state/tmpdir"
        export MOCK_ADB_PULL_FIXTURE="$TMP/fixtures/Magisk v31.1.apk"
        [ -n "$serial" ] && export SERIAL="$serial"
        for kv in "$@"; do export "$kv"; done
        bash "$SCRIPT" >"$state/out.txt" 2>&1
    ) || rc=$?
    echo "$rc" > "$state/rc"
}

rc_of() { cat "$TMP/$1/rc" 2>/dev/null; }
has_push() { grep -qE "push .+ /data/local/tmp/lspriv-delta/$2$" "$TMP/$1/calls.log" 2>/dev/null; }
no_push() { ! grep -q " push " "$TMP/$1/calls.log" 2>/dev/null; }

# --- success via pulled APK, auto single device ---
run_case setup_success success ""
check "setup_success rc=0" [ "$(rc_of setup_success)" = "0" ]
check "setup_success output staged" grep -q "staged payload" "$TMP/setup_success/out.txt"
check "setup_success pushed lsprivilege" has_push setup_success "lsprivilege"
check "setup_success pushed profile.bin" has_push setup_success "profile.bin"
check "setup_success pushed session.sh" has_push setup_success "session.sh"
check "setup_success pushed magisk/magisk" has_push setup_success "magisk/magisk"
check "setup_success pushed libs/libmagisk.so" has_push setup_success "magisk/libs/libmagisk.so"
check "setup_success pushed libs/libbusybox.so" has_push setup_success "magisk/libs/libbusybox.so"
check "setup_success pushed libs/libmagiskboot.so" has_push setup_success "magisk/libs/libmagiskboot.so"
check "setup_success pushed libs/libmagiskinit.so" has_push setup_success "magisk/libs/libmagiskinit.so"
check "setup_success pushed libs/libmagiskpolicy.so" has_push setup_success "magisk/libs/libmagiskpolicy.so"
check "setup_success pushed assets/util_functions.sh" has_push setup_success "magisk/assets/util_functions.sh"
check "setup_success pushed assets/boot_patch.sh" has_push setup_success "magisk/assets/boot_patch.sh"
check "setup_success pushed assets/addon.d.sh" has_push setup_success "magisk/assets/addon.d.sh"
check "setup_success chmod ran" grep -q "chmod 755" "$TMP/setup_success/calls.log"
check "setup_success pulled apk" grep -q " pull " "$TMP/setup_success/calls.log"
check "setup_success temp cleanup" [ -z "$(ls -A "$TMP/setup_success/tmpdir")" ]

case "$(uname -s 2>/dev/null)" in
    MINGW*|MSYS*|CYGWIN*)
        check "setup_success push uses native host path" grep -qE " push [A-Za-z]:[/\]" "$TMP/setup_success/calls.log" ;;
esac

# --- CRLF-terminated `adb devices` output ---
run_case setup_crlf_devices crlf_devices ""
check "setup_crlf_devices rc=0" [ "$(rc_of setup_crlf_devices)" = "0" ]
check "setup_crlf_devices auto-selected" grep -q "auto-selected device MOCK01" "$TMP/setup_crlf_devices/out.txt"

# --- local APK path with spaces ---
run_case setup_local_apk success MOCK01 "MAGISK_APK=$TMP/fixtures/Magisk v31.1.apk"
check "setup_local_apk rc=0" [ "$(rc_of setup_local_apk)" = "0" ]
check "setup_local_apk no pull" bash -c "! grep -q ' pull ' '$TMP/setup_local_apk/calls.log'"
check "setup_local_apk pushed magisk/magisk" has_push setup_local_apk "magisk/magisk"

# --- wrong version ---
run_case setup_wrong_version wrong_version MOCK01
check "setup_wrong_version rc!=0" [ "$(rc_of setup_wrong_version)" != "0" ]
check "setup_wrong_version message" grep -q "31.1" "$TMP/setup_wrong_version/out.txt"
check "setup_wrong_version no push" no_push setup_wrong_version

# --- app not installed ---
run_case setup_no_app no_app MOCK01
check "setup_no_app rc!=0" [ "$(rc_of setup_no_app)" != "0" ]
check "setup_no_app message" grep -q "not installed" "$TMP/setup_no_app/out.txt"
check "setup_no_app no push" no_push setup_no_app

# --- APK missing entry ---
run_case setup_missing_entry success MOCK01 "MOCK_ADB_PULL_FIXTURE=$TMP/fixtures/Magisk-missing.apk"
check "setup_missing_entry rc!=0" [ "$(rc_of setup_missing_entry)" != "0" ]
check "setup_missing_entry names entry" grep -q "libmagisk.so" "$TMP/setup_missing_entry/out.txt"
check "setup_missing_entry no push" no_push setup_missing_entry

# --- wrong model ---
run_case setup_wrong_model wrong_model MOCK01
check "setup_wrong_model rc!=0" [ "$(rc_of setup_wrong_model)" != "0" ]
check "setup_wrong_model message" grep -q "unsupported device/build" "$TMP/setup_wrong_model/out.txt"
check "setup_wrong_model no push" no_push setup_wrong_model

# --- multi device without serial ---
run_case setup_multi_device multi_device ""
check "setup_multi_device rc!=0" [ "$(rc_of setup_multi_device)" != "0" ]
check "setup_multi_device message" grep -q "exactly one device" "$TMP/setup_multi_device/out.txt"
check "setup_multi_device no push" no_push setup_multi_device

# --- missing local APK ---
run_case setup_missing_apk success MOCK01 "MAGISK_APK=$TMP/fixtures/does-not-exist.apk"
check "setup_missing_apk rc!=0" [ "$(rc_of setup_missing_apk)" != "0" ]
check "setup_missing_apk message" grep -q "Magisk APK not found" "$TMP/setup_missing_apk/out.txt"
check "setup_missing_apk no push" no_push setup_missing_apk

# --- syntax ---
check "bash -n setup-device.sh" bash -n "$SCRIPT"

echo "setup-device.sh tests: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = "0" ]
