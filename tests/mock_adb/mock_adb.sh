#!/usr/bin/env bash
# Minimal scenario-driven mock of the `adb` CLI for the DT1901A test suites.
# Reads MOCK_ADB_SCENARIO / MOCK_ADB_STATE and appends every invocation to
# $MOCK_ADB_STATE/calls.log. Not part of the runtime deployment.
set -u
STATE=${MOCK_ADB_STATE:?MOCK_ADB_STATE is required}
SCEN=${MOCK_ADB_SCENARIO:-success}
mkdir -p "$STATE"
printf '%s\n' "$*" >> "$STATE/calls.log"

if [ "${1:-}" = "-s" ]; then shift 2; fi
cmd=${1:-}
[ $# -gt 0 ] && shift

if [ "$cmd" = "devices" ]; then
    echo "List of devices attached"
    case "$SCEN" in
        multi_device) printf 'MOCK01\tdevice\nMOCK02\tdevice\n' ;;
        none_device) ;;
        *) printf 'MOCK01\tdevice\n' ;;
    esac
    echo
    exit 0
fi
if [ "$cmd" = "wait-for-device" ]; then exit 0; fi
if [ "$cmd" = "pull" ]; then
    # args: <remote> <local>
    remote=${1:-}; local=${2:-}
    if [ -n "${MOCK_ADB_PULL_FIXTURE:-}" ] && [ -f "$MOCK_ADB_PULL_FIXTURE" ]; then
        cp "$MOCK_ADB_PULL_FIXTURE" "$local" && exit 0
    fi
    echo "adb: error: failed to stat remote object '$remote'" >&2
    exit 1
fi
if [ "$cmd" != "shell" ]; then exit 0; fi

s=$*
perf=$(cat "$STATE/perf_harden" 2>/dev/null || echo 1)
launched=$(cat "$STATE/launched" 2>/dev/null || echo 0)

# Setup-device queries.
case "$s" in
    "pm path "*)
        if [ "$SCEN" = "no_app" ]; then exit 0; fi
        echo "package:/data/app/~~mock/com.topjohnwu.magisk-mock/base.apk"; exit 0 ;;
    "dumpsys package "*)
        if [ "$SCEN" = "no_app" ]; then exit 0; fi
        if [ "$SCEN" = "wrong_version" ]; then echo "    versionName=30.4"; else echo "    versionName=31.1"; fi
        exit 0 ;;
    "mkdir -p "*) exit 0 ;;
esac

# Exact simple queries first.
case "$s" in
    "getprop sys.boot_completed") echo 1; exit 0 ;;
    "getprop ro.product.model")
        if [ "$SCEN" = "wrong_model" ]; then echo OTHER; else echo DT1901A; fi
        exit 0 ;;
    "uname -r")
        if [ "$SCEN" = "wrong_kernel" ]; then echo "4.14.999-perf+"; else echo "4.14.117-perf+"; fi
        exit 0 ;;
    "getprop ro.build.fingerprint")
        if [ "$SCEN" = "wrong_fingerprint" ]; then echo "OTHER/build/fingerprint"; else echo "SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys"; fi
        exit 0 ;;
    "getenforce") echo Enforcing; exit 0 ;;
    "cat /proc/sys/kernel/perf_event_paranoid")
        if [ "$SCEN" = "no_paranoid_change" ]; then echo 3
        elif [ "$perf" = "0" ]; then echo 1
        else echo 3; fi
        exit 0 ;;
    "setprop security.perf_harden 0") echo 0 > "$STATE/perf_harden"; exit 0 ;;
    "setprop security.perf_harden 1") echo 1 > "$STATE/perf_harden"; exit 0 ;;
esac

case "$s" in
    "taskset -p "*)
        if [ "$SCEN" = "cpus_missing" ]; then
            echo "pid 1234's current affinity mask: 6f"; exit 0
        fi
        if [ "$SCEN" = "cpus_late" ]; then
            n=$(cat "$STATE/cpu_calls" 2>/dev/null || echo 0)
            n=$((n + 1)); echo "$n" > "$STATE/cpu_calls"
            if [ "$n" -le 1 ]; then echo "pid 1234's current affinity mask: 6f"; else echo "pid 1234's current affinity mask: ff"; fi
            exit 0
        fi
        echo "pid 1234's current affinity mask: ff"; exit 0 ;;
    "test -f "*)
        if [ "$SCEN" = "missing_file" ] && [[ "$s" == *profile.bin* ]]; then exit 1; fi
        exit 0 ;;
    "chmod "*)
        exit 0 ;;
    "test -x /system/xbin/su"*)
        if [ "$SCEN" = "already_rooted" ] || [ "$launched" = "1" ]; then exit 0; else exit 1; fi ;;
    "./lsprivilege"*|*"cd '/data/local/tmp/lspriv-delta'"*"./lsprivilege"*)
        echo 1 > "$STATE/launched"; echo launched; exit 0 ;;
    "cat '/data/local/tmp/lspriv-delta/session.log'"*)
        if [ "$SCEN" = "timeout" ]; then exit 0; fi
        if [ "$launched" = "1" ] || [ "$SCEN" = "already_rooted" ]; then
            printf '[*] session: done enforce=Enforcing\n'
        fi
        exit 0 ;;
    "cat /data/local/tmp/lspriv-delta/session.log"*)
        if [ "$SCEN" = "timeout" ]; then exit 0; fi
        if [ "$launched" = "1" ]; then printf '[*] session: done enforce=Enforcing\n'; fi
        exit 0 ;;
    "tail -40 "*)
        echo "(mock log tail)"; exit 0 ;;
    "/system/xbin/su -c id -u"*)
        if [ "$SCEN" = "already_rooted" ] || [ "$launched" = "1" ]; then echo 0; exit 0; else exit 1; fi ;;
    "echo \"  enforce="*)
        echo "  enforce=Enforcing magiskd=1234"
        echo "  uid=0(root) gid=0(root)"
        echo "  Enforcing"
        echo "  u:r:magisk:s0"
        echo "  31.1:MAGISK:R"
        exit 0 ;;
    *"/debug_ramdisk/magisk -v"*)
        echo "31.1:MAGISK:R"; exit 0 ;;
    *"pidof magiskd"*)
        echo 1234; exit 0 ;;
esac
exit 0
