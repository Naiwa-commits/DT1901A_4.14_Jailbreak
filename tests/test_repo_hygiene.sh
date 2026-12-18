#!/usr/bin/env bash
# Fresh-clone hygiene checks: line endings / hash stability on a default
# Windows clone (core.autocrlf=true) plus payload + profile reproducibility.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP="$ROOT/.test-tmp/repo-hygiene"
rm -rf "$TMP"
mkdir -p "$TMP"

PASS=0
FAIL=0
check() {
    local name="$1"; shift
    if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $name"; fi
}

if ! git -c core.autocrlf=true clone --quiet --no-hardlinks "$ROOT" "$TMP/clone" 2>/dev/null; then
    echo "FAIL: git clone"
    exit 1
fi
C="$TMP/clone"

check "session.sh md5 in fresh clone" [ "$(md5sum "$C/scripts/device/session.sh" | cut -d' ' -f1)" = "84f15531d759d161389670a4f7c23041" ]
check "session.sh LF only" bash -c "! grep -q $'\r' '$C/scripts/device/session.sh'"
check "restore-root.sh LF only" bash -c "! grep -q $'\r' '$C/scripts/restore-root.sh'"
check "setup-device.sh LF only" bash -c "! grep -q $'\r' '$C/scripts/setup-device.sh'"
check "SHA256SUMS verifies in fresh clone" bash -c "cd '$C' && sha256sum -c payload/SHA256SUMS.txt >/dev/null 2>&1"
check "profile regenerates in fresh clone" bash -c "cd '$C' && python -I profiles/dt1901a/make_profile_bin.py profiles/dt1901a/4.14.117-perf+.conf '$TMP/regen.bin' >/dev/null 2>&1 && [ \"\$(md5sum '$TMP/regen.bin' | cut -d' ' -f1)\" = '2cc4c398367aed4e61da49fd08f068e2' ]"
check "bash -n restore-root.sh in clone" bash -n "$C/scripts/restore-root.sh"
check "bash -n setup-device.sh in clone" bash -n "$C/scripts/setup-device.sh"
check "payload/session hashes in clone" bash -c "[ \"\$(cd '$C' && sha256sum payload/lsprivilege | cut -d' ' -f1)\" = 'e38922a854d2267d6b99bafb718ee29a3e3fa6d417d638f1204b24bfc276382d' ]"

echo "repo hygiene tests: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = "0" ]
