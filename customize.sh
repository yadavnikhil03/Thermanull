# shellcheck shell=sh
# Sourced by the Magisk / KernelSU / APatch installer.
# shellcheck disable=SC2154

MODDIR="$MODPATH"
# shellcheck source=bin/common.sh
. "$MODPATH/bin/common.sh"

# APatch and KernelSU also export MAGISK_VER for compatibility, so test them first
if [ "$APATCH" = "true" ]; then
  ROOT_MGR="APatch ${APATCH_VER}"
elif [ "$KSU" = "true" ]; then
  ROOT_MGR="KernelSU ${KSU_VER}"
else
  ROOT_MGR="Magisk ${MAGISK_VER}"
fi

ui_print "- Thermanull $(module_prop version) by yadavnikhil03"
ui_print "- Device  : $(getprop ro.product.device) ($(getprop ro.product.model))"
ui_print "- Android : $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk))"
ui_print "- Manager : ${ROOT_MGR}"

reason="$(check_device)" || abort "! ${reason}"

if [ ! -d /vendor/etc/thermal ]; then
  abort "! /vendor/etc/thermal is missing; this ROM does not use the stock thermal policies."
fi

if [ -f "$CONF_FILE" ]; then
  ui_print "- Keeping your existing settings"
else
  ui_print "- Default profile: Balanced (95C SoC / 60C board)"
fi

# v1.0.0 kept its log in a directory any shell user can write to
rm -f /data/local/tmp/thermanull.log

set_perm_recursive "$MODPATH" 0 0 0755 0644
for sh_file in post-fs-data.sh service.sh action.sh uninstall.sh bin/thermanull_ctl.sh; do
  set_perm "$MODPATH/$sh_file" 0 0 0755
done

ui_print "- Done. Reboot to activate."
