#!/system/bin/sh
# Runs before zygote/thermal_core; never call setprop here to avoid boot deadlocks.

MODDIR="${0%/*}"
LOGFILE="/data/local/tmp/thermanull.log"

[ -f "$MODDIR/disable" ] && exit 0
[ -f "$MODDIR/remove" ] && exit 0

for extra_bin in /data/adb/ap/bin /data/adb/ksu/bin /data/adb/magisk /system/bin /vendor/bin; do
    if [ -d "$extra_bin" ]; then
        case ":$PATH:" in
            *":$extra_bin:"*) ;;
            *) PATH="${extra_bin}:${PATH}" ;;
        esac
    fi
done
export PATH

mkdir -p /data/local/tmp 2>/dev/null
if [ ! -e /dev/.thermanull_log_init ]; then
    : > "$LOGFILE"
    chmod 0644 "$LOGFILE" 2>/dev/null
    : > /dev/.thermanull_log_init
fi

log_msg() {
    echo "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null) | [post-fs-data] $*" >> "$LOGFILE"
}

# Prefer active generated profile over bundled Balanced default
ACTIVE_ROOT="/data/adb/thermanull/active"
SYS_ROOT="${MODDIR}/system/vendor/etc"

bind_file() {
    src="$1"
    dst="$2"
    [ -f "$src" ] && [ -e "$dst" ] || return 1
    cmp -s "$src" "$dst" 2>/dev/null && return 0

    chcon u:object_r:vendor_configs_file:s0 "$src" 2>/dev/null
    # Bind into PID 1 mount namespace for root managers without a metamodule
    nsenter -t 1 -m -- mount -o bind "$src" "$dst" 2>/dev/null || mount -o bind "$src" "$dst" 2>/dev/null
}

mounted_cnt=0
already_cnt=0
failed_cnt=0

for sub in thermal advance_thermal_mitigation; do
    src_dir="${SYS_ROOT}/${sub}"
    [ -d "${ACTIVE_ROOT}/${sub}" ] && src_dir="${ACTIVE_ROOT}/${sub}"
    dst_dir="/vendor/etc/${sub}"
    [ -d "$src_dir" ] && [ -d "$dst_dir" ] || continue

    for src in "$src_dir"/*; do
        [ -f "$src" ] || continue
        name="${src##*/}"
        dst="${dst_dir}/${name}"
        [ -e "$dst" ] || continue
        if cmp -s "$src" "$dst" 2>/dev/null; then
            already_cnt=$((already_cnt + 1))
        elif bind_file "$src" "$dst" && cmp -s "$src" "$dst" 2>/dev/null; then
            mounted_cnt=$((mounted_cnt + 1))
        else
            failed_cnt=$((failed_cnt + 1))
        fi
    done
done

log_msg "Early overlay sync: pre_mounted=${already_cnt}, bind_mounted=${mounted_cnt}, failed=${failed_cnt}"
exit 0
