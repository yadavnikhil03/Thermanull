#!/system/bin/sh

for extra_bin in /data/adb/ap/bin /data/adb/ksu/bin /data/adb/magisk /system/bin /vendor/bin; do
    if [ -d "$extra_bin" ]; then
        case ":$PATH:" in
            *":$extra_bin:"*) ;;
            *) PATH="${extra_bin}:${PATH}" ;;
        esac
    fi
done
export PATH

AWK_BIN="/system/bin/awk"
[ -x "$AWK_BIN" ] || AWK_BIN="$(command -v awk 2>/dev/null)"

# Stop thermal_core before wiping cached runtime configs
stop thermal_core 2>/dev/null

# Unmount any leftover bind-mounts owned by this module
for dst in /vendor/etc/thermal/*.conf /vendor/etc/advance_thermal_mitigation/*.json; do
    [ -e "$dst" ] || continue
    tries=0
    while [ "$tries" -lt 2 ]; do
        has_bind=""
        if [ -n "$AWK_BIN" ]; then
            has_bind="$("$AWK_BIN" -v p="$dst" '$5 == p && ($4 ~ /thermanull/) { print 1; exit }' /proc/1/mountinfo /proc/self/mountinfo 2>/dev/null)"
        fi
        [ "$has_bind" = "1" ] || break
        nsenter -t 1 -m -- umount "$dst" 2>/dev/null || umount "$dst" 2>/dev/null || break
        tries=$((tries + 1))
    done
done

rm -rf /data/adb/thermanull /data/local/tmp/thermanull.log
rm -f /data/vendor/thermal/*.conf /data/vendor/.tp/*.conf 2>/dev/null
rm -f /dev/.thermanull_log_init
rmdir /dev/.thermanull_lock 2>/dev/null

start thermal_core 2>/dev/null
start thermald 2>/dev/null
start frs 2>/dev/null

exit 0
