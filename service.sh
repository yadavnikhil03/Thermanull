#!/system/bin/sh

MODDIR="${0%/*}"

[ -f "$MODDIR/disable" ] && exit 0
[ -f "$MODDIR/remove" ] && exit 0

exec /system/bin/sh "${MODDIR}/bin/thermanull_ctl.sh" boot
