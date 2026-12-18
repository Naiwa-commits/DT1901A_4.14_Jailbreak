#!/usr/bin/env bash
# setup-device.sh — one-time payload staging for SMARTISAN DT1901A (4.14.117)
#
# Stages everything restore-root.sh needs into /data/local/tmp/lspriv-delta:
#   - payload/lsprivilege, profiles/dt1901a/profile-delta-4.14.117.bin (as
#     profile.bin), scripts/device/session.sh
#   - the Magisk v31.1 runtime files, extracted from the Magisk APK that is
#     installed on the phone (or from a local APK path you provide)
#
# Requirements: DT1901A on the exact build fingerprint below, Magisk v31.1 app
# installed on the phone, USB debugging enabled, adb + unzip on this host.
# The repository does NOT bundle Magisk; only the user's own APK is used.
#
# Usage:
#   bash scripts/setup-device.sh
#   SERIAL=<serial> bash scripts/setup-device.sh
#   MAGISK_APK=/path/to/Magisk-v31.1.apk bash scripts/setup-device.sh
#
# Optional env: ADB (default `adb`), SERIAL (default auto when exactly one
# device), DIR (default /data/local/tmp/lspriv-delta), MANAGER (default
# com.topjohnwu.magisk), MAGISK_APK (local APK; otherwise pulled from device).
set -u
export MSYS_NO_PATHCONV=1

ADB=${ADB:-adb}
SERIAL=${SERIAL:-}
DIR=${DIR:-/data/local/tmp/lspriv-delta}
MANAGER=${MANAGER:-com.topjohnwu.magisk}
MAGISK_APK=${MAGISK_APK:-}

EXPECTED_MODEL="DT1901A"
EXPECTED_KERNEL="4.14.117-perf+"
EXPECTED_FINGERPRINT="SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys"

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
PAYLOAD="$ROOT/payload/lsprivilege"
PROFILE="$ROOT/profiles/dt1901a/profile-delta-4.14.117.bin"
SESSION="$ROOT/scripts/device/session.sh"

die() { echo "ERROR: $*" >&2; exit 1; }

# Git Bash / MSYS passes POSIX paths to our own shell tools correctly, but
# native adb.exe needs Windows-style local paths when MSYS_NO_PATHCONV=1.
UNAME_S=$(uname -s 2>/dev/null || echo unknown)
case "$UNAME_S" in
    MINGW*|MSYS*|CYGWIN*) HOST_PATH_CONVERT=cygpath ;;
    *) HOST_PATH_CONVERT="" ;;
esac
host_path() {
    if [ -n "$HOST_PATH_CONVERT" ] && command -v "$HOST_PATH_CONVERT" >/dev/null 2>&1; then
        "$HOST_PATH_CONVERT" -w "$1"
    else
        printf '%s
' "$1"
    fi
}

SHA_LSPRIVILEGE=e38922a854d2267d6b99bafb718ee29a3e3fa6d417d638f1204b24bfc276382d
SHA_PROFILE=3af12191bc7dedacb7cd68e72afa94954db766cf753140a4e03c264ff149bd73
SHA_SESSION=7d3c5a3a824c657afe2fadae95acc4658b4d9f163e289a9d26598daa8a0f15c3
sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        return 1
    fi
}
verify_local_hash() {
    local file="$1" expected="$2" actual
    if ! command -v sha256sum >/dev/null 2>&1 && ! command -v shasum >/dev/null 2>&1; then
        echo "[!] sha256sum/shasum not found; skipping local hash check for $file" >&2
        return 0
    fi
    actual=$(sha256_of "$file") || die "hash tool failed for $file"
    [ "$actual" = "$expected" ] || die "local file hash mismatch: $file (got $actual, expected $expected). Re-clone the repo or check line endings."
}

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

for f in "$PAYLOAD" "$PROFILE" "$SESSION"; do
    [ -f "$f" ] || die "local payload file missing: $f"
done
verify_local_hash "$PAYLOAD" "$SHA_LSPRIVILEGE"
verify_local_hash "$PROFILE" "$SHA_PROFILE"
verify_local_hash "$SESSION" "$SHA_SESSION"
echo "[+] local sha256 ok: lsprivilege=$SHA_LSPRIVILEGE profile=$SHA_PROFILE session=$SHA_SESSION"

ver=$(adb_cmd shell "dumpsys package $MANAGER" 2>/dev/null | tr -d '\r' | sed -n 's/.*versionName=\([^ ]*\).*/\1/p' | head -n 1)
if [ -z "$ver" ]; then
    die "Magisk app ($MANAGER) is not installed on the device. Install Magisk v31.1 first."
fi
[ "$ver" = "31.1" ] || die "Magisk app versionName must be 31.1 (found '$ver'). Install Magisk v31.1 first."

command -v unzip >/dev/null 2>&1 || die "unzip not found (required to extract the Magisk APK on this host)"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/dt1901a-setup.XXXXXX") || die "mktemp failed"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

if [ -n "$MAGISK_APK" ]; then
    [ -f "$MAGISK_APK" ] || die "Magisk APK not found: $MAGISK_APK"
    apk="$MAGISK_APK"
else
    pkgline=$(adb_cmd shell "pm path $MANAGER" 2>/dev/null | tr -d '\r' | grep '^package:' | head -n 1)
    [ -n "$pkgline" ] || die "Magisk app ($MANAGER) is not installed on the device. Install Magisk v31.1 first."
    remote=${pkgline#package:}
    apk="$TMP/Magisk.apk"
    adb_cmd pull "$remote" "$(host_path "$apk")" >/dev/null 2>&1 || die "adb pull failed for $remote"
    [ -f "$apk" ] || die "adb pull did not produce $apk"
fi

echo "[*] extracting Magisk payload from APK ..."
mkdir -p "$TMP/extract" "$TMP/stage/magisk/libs" "$TMP/stage/magisk/assets"
unzip -o -q "$apk" \
    "lib/arm64-v8a/libmagisk.so" \
    "lib/arm64-v8a/libbusybox.so" \
    "lib/arm64-v8a/libmagiskboot.so" \
    "lib/arm64-v8a/libmagiskinit.so" \
    "lib/arm64-v8a/libmagiskpolicy.so" \
    "assets/util_functions.sh" \
    "assets/boot_patch.sh" \
    "assets/addon.d.sh" \
    -d "$TMP/extract" >/dev/null 2>&1 || true

for e in \
    "lib/arm64-v8a/libmagisk.so" \
    "lib/arm64-v8a/libbusybox.so" \
    "lib/arm64-v8a/libmagiskboot.so" \
    "lib/arm64-v8a/libmagiskinit.so" \
    "lib/arm64-v8a/libmagiskpolicy.so" \
    "assets/util_functions.sh" \
    "assets/boot_patch.sh" \
    "assets/addon.d.sh"; do
    [ -f "$TMP/extract/$e" ] || die "Magisk APK is missing entry: $e"
done

cp "$TMP/extract/lib/arm64-v8a/libmagisk.so" "$TMP/stage/magisk/magisk"
cp "$TMP/extract/lib/arm64-v8a/libmagisk.so" "$TMP/stage/magisk/libs/libmagisk.so"
for l in libbusybox.so libmagiskboot.so libmagiskinit.so libmagiskpolicy.so; do
    cp "$TMP/extract/lib/arm64-v8a/$l" "$TMP/stage/magisk/libs/$l"
done
for a in util_functions.sh boot_patch.sh addon.d.sh; do
    cp "$TMP/extract/assets/$a" "$TMP/stage/magisk/assets/$a"
done

echo "[*] pushing payload to $DIR ..."
adb_cmd shell "mkdir -p '$DIR' '$DIR/magisk/libs' '$DIR/magisk/assets'" >/dev/null 2>&1 || die "failed to create $DIR on device"

push_file() {
    adb_cmd push "$(host_path "$1")" "$2" >/dev/null 2>&1 || die "adb push failed: $1 -> $2"
}
push_file "$PAYLOAD" "$DIR/lsprivilege"
push_file "$PROFILE" "$DIR/profile.bin"
push_file "$SESSION" "$DIR/session.sh"
push_file "$TMP/stage/magisk/magisk" "$DIR/magisk/magisk"
for l in libmagisk.so libbusybox.so libmagiskboot.so libmagiskinit.so libmagiskpolicy.so; do
    push_file "$TMP/stage/magisk/libs/$l" "$DIR/magisk/libs/$l"
done
for a in util_functions.sh boot_patch.sh addon.d.sh; do
    push_file "$TMP/stage/magisk/assets/$a" "$DIR/magisk/assets/$a"
done

adb_cmd shell "chmod 755 '$DIR/lsprivilege' '$DIR/session.sh' '$DIR/magisk/magisk'" >/dev/null 2>&1 || die "chmod failed on device"

echo "[+] staged payload to $DIR (lsprivilege, profile.bin, session.sh, magisk/{magisk,libs,assets})"
echo "[+] next: run restore-root (scripts/restore-root.sh or scripts/restore-root.cmd)"
