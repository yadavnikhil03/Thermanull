DEV_PROP="$(getprop ro.product.device)"
[ -z "$DEV_PROP" ] && DEV_PROP="$(getprop ro.product.vendor.device)"
[ -z "$DEV_PROP" ] && DEV_PROP="$(getprop ro.build.product)"

MODEL_PROP="$(getprop ro.product.model)"
SKU_PROP="$(getprop ro.boot.hardware.sku)"
HW_PROP="$(getprop ro.hardware)"
PLAT_PROP="$(getprop ro.board.platform)"
ANDROID_REL="$(getprop ro.build.version.release)"
ANDROID_SDK="${API:-$(getprop ro.build.version.sdk)}"

# Check APatch/KSU before MAGISK_VER since both export compatibility shims
ROOT_MGR="Unknown"
if [ "$APATCH" = "true" ] || [ -n "$APATCH_VER" ]; then
  ROOT_MGR="APatch ${APATCH_VER}"
elif [ "$KSU" = "true" ] || [ -n "$KSU_VER" ]; then
  ROOT_MGR="KernelSU ${KSU_VER}"
elif [ -n "$MAGISK_VER" ]; then
  ROOT_MGR="Magisk ${MAGISK_VER}"
fi

MOD_VER="$(grep '^version=' "$MODPATH/module.prop" 2>/dev/null | head -n 1 | cut -d'=' -f2)"

ui_print "- Thermanull ${MOD_VER:-v1.0.0} by yadavnikhil03"
ui_print "- Device  : ${DEV_PROP} (${MODEL_PROP}, ${SKU_PROP:-unknown})"
ui_print "- Platform: ${PLAT_PROP:-$HW_PROP} / Android ${ANDROID_REL} (SDK ${ANDROID_SDK})"
ui_print "- Manager : ${ROOT_MGR}"

case "$DEV_PROP" in
  Galaga|galaga|GalagaIND|GalagaEEA|GalagaJPN) ;;
  *)
    abort "! Unsupported device '$DEV_PROP' (expected Galaga / CMF Phone 2 Pro)."
    ;;
esac

if [ "$HW_PROP" != "mt6878" ] && [ "$PLAT_PROP" != "mt6878" ]; then
  abort "! Unsupported SoC '${HW_PROP:-$PLAT_PROP}' (expected mt6878)."
fi

case "$ANDROID_SDK" in
  35|36) ;;
  *)
    abort "! Unsupported Android SDK '${ANDROID_SDK}' (supported: 35, 36)."
    ;;
esac

# Drop vendor overlays on AOSP custom ROMs without stock thermal folders
if [ ! -d /vendor/etc/thermal ]; then
  ui_print "- /vendor/etc/thermal not found; skipping .conf overlay"
  rm -rf "$MODPATH/system/vendor/etc/thermal"
  rm -rf "$MODPATH/defaults/stock/thermal"
fi

if [ ! -d /vendor/etc/advance_thermal_mitigation ]; then
  rm -rf "$MODPATH/system/vendor/etc/advance_thermal_mitigation"
  rm -rf "$MODPATH/defaults/stock/advance_thermal_mitigation"
fi

CONF_DIR="/data/adb/thermanull"
mkdir -p "$CONF_DIR" 2>/dev/null
if [ ! -f "$CONF_DIR/config.prop" ]; then
  cat > "$CONF_DIR/config.prop" <<'EOF'
PRESET=balanced
TJ_MAX=95
TPCB_TARGET=60
CORE_ISOLATE=safe
STOP_FRS=1
ATMC_MODE=turbo
CHARGER_GUARD=always
PERF_TUNE=balanced
LOG_MODE=compact
EOF
  chmod 0644 "$CONF_DIR/config.prop" 2>/dev/null
  ui_print "- Default profile: Balanced (95C SoC / 60C PCB)"
else
  # Drop active cache so updated module regenerates overlays cleanly
  rm -rf "$CONF_DIR/active" 2>/dev/null
  ui_print "- Keeping existing config in $CONF_DIR/config.prop"
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
for sh_file in \
  "$MODPATH/post-fs-data.sh" \
  "$MODPATH/service.sh" \
  "$MODPATH/action.sh" \
  "$MODPATH/uninstall.sh" \
  "$MODPATH/bin/thermanull_ctl.sh"; do
  [ -f "$sh_file" ] && set_perm "$sh_file" 0 0 0755
done

if [ -d "$MODPATH/system/vendor/etc/thermal" ]; then
  set_perm_recursive "$MODPATH/system/vendor/etc/thermal" 0 0 0755 0644 u:object_r:vendor_configs_file:s0
fi
if [ -d "$MODPATH/system/vendor/etc/advance_thermal_mitigation" ]; then
  set_perm_recursive "$MODPATH/system/vendor/etc/advance_thermal_mitigation" 0 0 0755 0644 u:object_r:vendor_configs_file:s0
fi
if [ -d "$MODPATH/defaults" ]; then
  set_perm_recursive "$MODPATH/defaults" 0 0 0755 0644 u:object_r:vendor_configs_file:s0
fi

if [ "$APATCH" = "true" ] || [ -n "$APATCH_VER" ] || [ "$KSU" = "true" ] || [ -n "$KSU_VER" ]; then
  [ ! -e /data/adb/metamodule ] && ui_print "- No metamodule detected; using bind-mount fallback"
fi

ui_print "- Done. Reboot to activate."
