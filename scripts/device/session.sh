#!/system/bin/sh
HOME=/data/local/tmp/lspriv-delta
LOG=$HOME/session.log
MLOG=$HOME/magisk-setup.log
M=/debug_ramdisk/magisk
STAGE=$HOME/magisk
exec > "$MLOG" 2>&1
echo "[*] custom magisk session start uid=$(id -u) enforce=$(getenforce) context=$(cat /proc/self/attr/current)"
setenforce 0 2>/dev/null
mkdir -p /debug_ramdisk
mount -t tmpfs magisk /debug_ramdisk 2>/dev/null || echo "[!] tmpfs mount failed"
mkdir -p /debug_ramdisk/.magisk/device
cp -f "$STAGE/magisk" "$M" || exit 1
chmod 755 "$M"
rm -rf /data/magisk
mkdir -p /data/magisk || exit 1
cp "$STAGE/libs/libmagisk.so" /data/magisk/magisk
cp "$STAGE/libs/libbusybox.so" /data/magisk/busybox
cp "$STAGE/libs/libmagiskboot.so" /data/magisk/magiskboot
cp "$STAGE/libs/libmagiskinit.so" /data/magisk/magiskinit
cp "$STAGE/libs/libmagiskpolicy.so" /data/magisk/magiskpolicy
cp "$STAGE/assets/util_functions.sh" /data/magisk/util_functions.sh
cp "$STAGE/assets/boot_patch.sh" /data/magisk/boot_patch.sh
cp "$STAGE/assets/addon.d.sh" /data/magisk/addon.d.sh
chmod 755 /data/magisk/*
echo "[*] loading magisk policy"
/data/magisk/magiskpolicy --live --magisk 2>&1
echo "[*] magiskpolicy rc=$?"
rm -f /debug_ramdisk/.magisk/device/socket
setsid "$M" --daemon > "$HOME/magiskd.log" 2>&1 < /dev/null &
i=0
while [ "$i" -lt 40 ]; do
    "$M" -v >> "$MLOG" 2>&1 && break
    sleep 1
    i=$((i + 1))
done
echo "[*] magisk -v after ${i}s: $("$M" -v 2>&1) pid=$(pidof magiskd 2>/dev/null)"
"$M" --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('bootloop',0);" >> "$MLOG" 2>&1
"$M" --post-fs-data >> "$MLOG" 2>&1
echo "[*] post-fs-data rc=$?"
sleep 2
if [ ! -b /debug_ramdisk/.magisk/device/preinit ]; then
    for U in /dev/block/by-name/userdata /dev/block/platform/soc/1d84000.ufshc/by-name/userdata; do
        if [ -e "$U" ]; then
            set -- $(ls -lL "$U" | awk '{print $5, $6}')
            maj=${1%,}
            min=$2
            mknod /debug_ramdisk/.magisk/device/preinit b "$maj" "$min" 2>/dev/null && break
        fi
    done
fi
"$M" --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('root_access',3);" >> "$MLOG" 2>&1
"$M" --sqlite "INSERT OR REPLACE INTO policies (uid,policy,until,logging,notification) VALUES (2000,2,0,1,1);" >> "$MLOG" 2>&1
APP=$(pm list packages -U 2>/dev/null | grep '^package:com.topjohnwu.magisk ' | awk '{print $2}' | cut -d: -f2)
[ -n "$APP" ] || APP=10191
echo "[*] magisk app uid=$APP"
if [ -n "$APP" ]; then
    "$M" --sqlite "INSERT OR REPLACE INTO policies (uid,policy,until,logging,notification) VALUES ($APP,2,0,1,1);" >> "$MLOG" 2>&1
fi
"$M" --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('bootloop',0);" >> "$MLOG" 2>&1
setenforce 1 2>/dev/null
ENF=$(getenforce 2>/dev/null)
echo "[*] magisk setup finished enforce=$ENF magiskd=$(pidof magiskd 2>/dev/null)"
echo "[*] session: done enforce=$ENF" > "$LOG"
if [ "$ENF" = "Enforcing" ]; then echo "[*] enforce=Enforcing" >> "$LOG"; fi
chmod 644 "$LOG" "$MLOG" "$HOME/magiskd.log" 2>/dev/null
exit 0
