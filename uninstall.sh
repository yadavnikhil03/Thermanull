#!/system/bin/sh
# Root managers run this during early boot, so it must not start or stop services.
# The reboot itself already dropped every bind mount and runtime value.

MODDIR="${0%/*}"
# shellcheck source=bin/common.sh
. "$MODDIR/bin/common.sh"

for f in $THERMAL_CONFS; do
    unmount_ours "${VENDOR_ETC}/thermal/${f}"
done
for f in $ATMC_FILES; do
    unmount_ours "${VENDOR_ETC}/advance_thermal_mitigation/${f}"
done

# thermal_core may cache the policy it loaded. Delete cached copies of ours only:
# plain text, or the same marker in the vendor's shifted encoding.
for f in "${ROOT}"/data/vendor/thermal/*.conf "${ROOT}"/data/vendor/.tp/*.conf; do
    [ -f "$f" ] || continue
    if grep -qF -e '# Custom thermal profile' -e '#!Exwyut("hftpeq&wzxfjnh' "$f"; then
        rm -f "$f"
    fi
done

rm -rf "$CONF_DIR" "$STATE_DIR" "${ROOT}/data/local/tmp/thermanull.log"
exit 0
