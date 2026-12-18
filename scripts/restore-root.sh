#!/usr/bin/env bash
# restore-root.sh — fast session-root recovery for SMARTISAN DT1901A (4.14.117)
#
# After a full reboot the GhostLock/Magisk session root is gone. This script:
#   1. verifies the connected device identity and staged files,
#   2. temporarily sets security.perf_harden=0 (perf_event_paranoid 3 -> 1),
#   3. runs the delta-port lsprivilege exploit with Magisk manager handoff,
#   4. waits for the root session script to finish (offline-permissive window
#      is closed again by session.sh via setenforce 1),
#   5. verifies /system/xbin/su + magiskd + Enforcing,
#   6. restores security.perf_harden=1 (paranoid=3) and leaves the session root
#      active until the next reboot.
#
# Usage:
#   bash scripts/restore-root.sh              # auto-selects the only adb device
#   SERIAL=<serial> bash scripts/restore-root.sh
#   ADB=/path/to/adb SERIAL=<serial> bash scripts/restore-root.sh
#
# Optional env: ADB (default `adb`), DIR (staged payload dir), MANAGER
# (Magisk package), WAIT_SECONDS (session marker wait, default 90),
# CPU_WAIT_SECONDS (wait for CPUs 4/5 in the affinity mask, default 60).
# Requires: DT1901A on the exact build fingerprint below + staged payload
# (run scripts/setup-device.sh first) + adb.
set -uo pipefail
export MSYS_NO_PATHCONV=1

ADB=${ADB:-adb}
SERIAL=${SERIAL:-}
DIR=${DIR:-/data/local/tmp/lspriv-delta}
MANAGER=${MANAGER:-com.topjohnwu.magisk}
WAIT_SECONDS=${WAIT_SECONDS:-90}
CPU_WAIT_SECONDS=${CPU_WAIT_SECONDS:-60}

EXPECTED_MODEL="DT1901A"
EXPECTED_KERNEL="4.14.117-perf+"
EXPECTED_FINGERPRINT="SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys"

die() { echo "ERROR: $*" >&2; exit 1; }

[ -x "$ADB" ] || command -v "$ADB" >/dev/null 2>&1 || die "adb not found: $ADB"

if [ -z "$SERIAL" ]; then
    count=$("$ADB" devices 2>/dev/null | tr -d '\r' | awk 'NR>1 && $2=="device"{n++} END{print n+0}')
    if [ "$count" != "1" ]; then
        die "expected exactly one device; pass SERIAL=<serial> (found $count)"
    fi
    SERIAL=$("$ADB" devices 2>/dev/null | tr -d '\r' | awk 'NR>1 && $2=="device"{print $1; exit}')
    [ -n "$SERIAL" ] || die "could not determine device serial; pass SERIAL=<serial>"
    echo "[*] auto-selected device $SERIAL"
fi

ADB_ARGS=(-s "$SERIAL")
adb_cmd() { "$ADB" "${ADB_ARGS[@]}" "$@"; }

echo "[*] waiting for device $SERIAL ..."
"$ADB" "${ADB_ARGS[@]}" wait-for-device || die "device not connected"

booted=""
for _ in $(seq 1 90); do
    booted=$(adb_cmd shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
    [ "$booted" = "1" ] && break
    sleep 1
done
[ "$booted" = "1" ] || die "sys.boot_completed is not 1"

model=$(adb_cmd shell getprop ro.product.model 2>/dev/null | tr -d '\r')
release=$(adb_cmd shell uname -r 2>/dev/null | tr -d '\r')
fingerprint=$(adb_cmd shell getprop ro.build.fingerprint 2>/dev/null | tr -d '\r')
echo "[*] device: model=$model kernel=$release"
echo "[*] fingerprint: $fingerprint"
if [ "$model" != "$EXPECTED_MODEL" ] || [ "$release" != "$EXPECTED_KERNEL" ] || [ "$fingerprint" != "$EXPECTED_FINGERPRINT" ]; then
    die "unsupported device/build: model=$model kernel=$release fingerprint=$fingerprint (expected $EXPECTED_MODEL / $EXPECTED_KERNEL / $EXPECTED_FINGERPRINT)"
fi

# Right after boot, big cores 4/5 may briefly be missing from the affinity
# mask (lsprivilege validates that the profile's CPUs 4/5 are allowed).
wait_required_cpus() {
    local mask val i
    for i in $(seq 1 "$CPU_WAIT_SECONDS"); do
        mask=$(adb_cmd shell 'taskset -p $$ 2>/dev/null' 2>/dev/null | tr -d '\r' | sed -n 's/.*mask: *//p' | tr -d ' \t' | head -n 1)
        if [ -z "$mask" ]; then
            return 0
        fi
        val=$((16#$mask))
        if (( (val & 0x30) == 0x30 )); then
            if [ "$i" -gt 1 ]; then echo "[*] required CPUs 4/5 available after ${i}s"; fi
            return 0
        fi
        sleep 1
    done
    die "required CPUs 4/5 not in allowed cpuset (affinity mask=$mask); wait for boot to settle or check CPU hotplug"
}
echo "[*] checking required CPUs 4/5 ..."
wait_required_cpus

for f in lsprivilege profile.bin session.sh magisk/magisk magisk/libs/libmagisk.so magisk/assets/util_functions.sh; do
    if ! adb_cmd shell "test -f '$DIR/$f'" >/dev/null 2>&1; then
        die "missing staged file $DIR/$f (run setup-device first: scripts/setup-device.sh or setup-device.cmd)"
    fi
done
adb_cmd shell "chmod 755 '$DIR/lsprivilege' '$DIR/session.sh' '$DIR/magisk/magisk'" >/dev/null 2>&1 || true

echo "[*] current state: enforce=$(adb_cmd shell getenforce 2>/dev/null | tr -d '\r') paranoid=$(adb_cmd shell cat /proc/sys/kernel/perf_event_paranoid 2>/dev/null | tr -d '\r')"

# Already rooted in the current boot: just verify and exit.
if adb_cmd shell "test -x /system/xbin/su && /system/xbin/su -c 'id -u' 2>/dev/null | grep -qx 0" >/dev/null 2>&1; then
    echo "[+] session root already active (Magisk su works); nothing to do."
    adb_cmd shell 'echo "  enforce=$(getenforce) magiskd=$(pidof magiskd 2>/dev/null)"; /system/xbin/su -c "id; cat /proc/self/attr/current" 2>&1; /debug_ramdisk/magisk -v 2>&1' || true
    exit 0
fi

restore_perf() {
    adb_cmd shell 'setprop security.perf_harden 1' >/dev/null 2>&1 || true
}
trap restore_perf EXIT

echo "[*] enabling perf sampling (setprop security.perf_harden 0) ..."
adb_cmd shell 'setprop security.perf_harden 0' || die "setprop security.perf_harden 0 failed"
sleep 1
paranoid=$(adb_cmd shell cat /proc/sys/kernel/perf_event_paranoid 2>/dev/null | tr -d '\r')
echo "[*] perf_event_paranoid=$paranoid"
[ "$paranoid" = "1" ] || die "perf_event_paranoid did not become 1 (got '$paranoid')"

echo "[*] launching GhostLock delta exploit + Magisk session handoff ..."
adb_cmd shell "cd '$DIR' && rm -f session.log magisk-setup.log magiskd.log run_restore.log && (LSPRIVILEGE_HOME='$DIR' LSPRIVILEGE_KSU_LOG='$DIR/session.log' TMPDIR='$DIR' ./lsprivilege --load-prebuilt-profile ./profile.bin --manager-package '$MANAGER' > run_restore.log 2>&1 &); echo launched" || die "launch failed"

echo "[*] waiting for session script markers ..."
session_ok=0
for i in $(seq 1 "$WAIT_SECONDS"); do
    log=$(adb_cmd shell "cat '$DIR/session.log' 2>/dev/null" 2>/dev/null | tr -d '\r')
    if echo "$log" | grep -q "session: done" && echo "$log" | grep -q "enforce=Enforcing"; then
        session_ok=1
        echo "[*] session markers seen after ${i}s"
        break
    fi
    sleep 1
done

if [ "$session_ok" != "1" ]; then
    echo "[-] session markers not found after ${WAIT_SECONDS}s; last logs:" >&2
    adb_cmd shell "tail -40 '$DIR/run_restore.log' 2>/dev/null; echo ---magisk---; tail -40 '$DIR/magisk-setup.log' 2>/dev/null" >&2 || true
    die "root restore failed"
fi

# Allow the LSPrivilege handoff wait and Magisk daemon/su teardown to settle.
sleep 3

echo "[*] verifying ..."
adb_cmd shell 'echo "  enforce=$(getenforce) magiskd=$(pidof magiskd 2>/dev/null)"; /system/xbin/su -c "id; getenforce; cat /proc/self/attr/current" 2>&1; /debug_ramdisk/magisk -v 2>&1' || true

root_uid=$(adb_cmd shell "/system/xbin/su -c id -u 2>/dev/null" | tr -d '\r')
enf=$(adb_cmd shell getenforce 2>/dev/null | tr -d '\r')
if [ "$root_uid" != "0" ]; then
    die "verification failed: su uid='$root_uid'"
fi
if [ "$enf" != "Enforcing" ]; then
    die "verification failed: SELinux is '$enf' (expected Enforcing)"
fi

echo "[*] restoring perf_harden=1 ..."
restore_perf
trap - EXIT
paranoid=$(adb_cmd shell cat /proc/sys/kernel/perf_event_paranoid 2>/dev/null | tr -d '\r')
echo "[+] session root ready: uid=0 (u:r:magisk:s0), SELinux=Enforcing, perf_event_paranoid=$paranoid"
echo "[+] Magisk app: com.topjohnwu.magisk should show 31.1 (31100) installed; session ends on reboot."
