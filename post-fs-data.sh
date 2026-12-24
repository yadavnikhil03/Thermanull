#!/system/bin/sh
# Blocking early-boot stage: never call setprop/start/stop here, it can deadlock boot.

MODDIR="${0%/*}"
[ -f "$MODDIR/disable" ] && exit 0
[ -f "$MODDIR/remove" ] && exit 0
# shellcheck source=bin/common.sh
. "$MODDIR/bin/common.sh"

# No profile rendered yet (first boot, Stock, or just updated): stay on factory files
active_is_current || exit 0

if ! reason="$(check_device)"; then
    log_info "[post-fs-data] ${reason}; keeping factory thermal files"
    exit 0
fi

# Boot-loop guard: service.sh clears the counter once Android finishes booting
fails="$(cat "$BOOT_PENDING" 2>/dev/null)"
case "$fails" in
    [0-9]) ;;
    *) fails=0 ;;
esac
if [ "$fails" -ge 2 ]; then
    touch "$MODDIR/disable"
    rm -rf "$ACTIVE_DIR" "$BOOT_PENDING"
    log_info "[post-fs-data] ${fails} unfinished boots in a row; module disabled itself"
    exit 0
fi
echo $((fails + 1)) > "$BOOT_PENDING"
sync

sync_overlays
log_info "[post-fs-data] overlays: mounted=${cnt_new} present=${cnt_ok} failed=${cnt_fail}"
exit 0
