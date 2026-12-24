#!/system/bin/sh
# Shared constants and helpers. Sourced by every lifecycle script and the controller.
# The caller must set MODDIR first.
# shellcheck disable=SC2034

# Filesystem prefix used only by tests/; always empty on a phone.
ROOT="${THERMANULL_TEST_ROOT:-}"

for extra_bin in /data/adb/ap/bin /data/adb/ksu/bin /data/adb/magisk /system/bin /vendor/bin; do
    if [ -d "$extra_bin" ]; then
        case ":$PATH:" in
            *":$extra_bin:"*) ;;
            *) PATH="${extra_bin}:${PATH}" ;;
        esac
    fi
done
export PATH

CONF_DIR="${ROOT}/data/adb/thermanull"
CONF_FILE="${CONF_DIR}/config.prop"
ACTIVE_DIR="${CONF_DIR}/active"
BOOT_PENDING="${CONF_DIR}/boot_pending"
LOGFILE="${CONF_DIR}/thermanull.log"
# tmpfs: cleared by every reboot, so it only describes the current boot
STATE_DIR="${ROOT}/dev/.thermanull"
VENDOR_ETC="${ROOT}/vendor/etc"

THERMAL_CONFS="
thermal.conf
thermal_mtbf.conf
thermal_policy_00.conf
thermal_policy_01.conf
thermal_policy_02.conf
thermal_policy_03.conf
thermal_policy_04.conf
thermal_policy_08.conf
thermal_policy_09.conf
thermal_policy_10.conf
thermal_policy_11.conf
thermal_policy_12.conf
thermal_policy_13.conf
thermal_policy_14.conf
thermal_policy_15.conf
"
ATMC_FILES="atmc.json atmc_ind.json"

log_info() {
    mkdir -p "$CONF_DIR" 2>/dev/null
    if [ -f "$LOGFILE" ] && [ "$(wc -c < "$LOGFILE")" -gt 131072 ]; then
        tail -n 300 "$LOGFILE" > "${LOGFILE}.tmp" && mv "${LOGFILE}.tmp" "$LOGFILE"
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') | $*" >> "$LOGFILE"
}

module_prop() {
    sed -n "s/^$1=//p" "${MODDIR}/module.prop" 2>/dev/null | head -n 1 | tr -d '\r'
}

# Prints a reason and fails when this is not the phone/firmware the policies were made for.
# Checked at install and at every boot, because an OTA can change the answer.
check_device() {
    dev="$(getprop ro.product.device)"
    [ -n "$dev" ] || dev="$(getprop ro.product.vendor.device)"
    [ -n "$dev" ] || dev="$(getprop ro.build.product)"
    case "$dev" in
        Galaga|galaga|GalagaIND|GalagaEEA|GalagaJPN) ;;
        *) echo "Unsupported device '${dev}' (expected Galaga / CMF Phone 2 Pro)"; return 1 ;;
    esac
    if [ "$(getprop ro.hardware)" != "mt6878" ] && [ "$(getprop ro.board.platform)" != "mt6878" ]; then
        echo "Unsupported SoC (expected mt6878)"
        return 1
    fi
    sdk="$(getprop ro.build.version.sdk)"
    case "$sdk" in
        35|36) ;;
        *) echo "Unsupported Android SDK '${sdk}' (supported: 35, 36)"; return 1 ;;
    esac
}

# thermal_core lives in PID 1's mount namespace; the WebUI shell may not.
in_init_ns() {
    nsenter -t 1 -m -- "$@" 2>/dev/null || "$@" 2>/dev/null
}

# Path of a file as PID 1 sees it
init_view() {
    if [ -e "${ROOT}/proc/1/root${1}" ]; then
        echo "${ROOT}/proc/1/root${1}"
    else
        echo "$1"
    fi
}

same_as_mounted() {
    cmp -s "$1" "$(init_view "$2")" 2>/dev/null
}

# Remove only binds that came from this module
unmount_ours() {
    tries=0
    while [ "$tries" -lt 5 ]; do
        awk -v p="$1" '$5 == p && $4 ~ /thermanull/ { f = 1 } END { exit !f }' \
            "${ROOT}/proc/1/mountinfo" 2>/dev/null || return 0
        in_init_ns umount "$1" || return 1
        tries=$((tries + 1))
    done
}

# Overlays rendered by another module version are never mounted
active_is_current() {
    [ -f "${ACTIVE_DIR}/.version" ] &&
        [ "$(cat "${ACTIVE_DIR}/.version")" = "$(module_prop versionCode)" ]
}

sync_one() {
    src="${ACTIVE_DIR}/$1"
    dst="${VENDOR_ETC}/$1"
    sync_changed=0
    [ -e "$dst" ] || return 0
    if [ "$use_active" -eq 1 ] && [ -s "$src" ]; then
        if same_as_mounted "$src" "$dst"; then
            cnt_ok=$((cnt_ok + 1))
            return 0
        fi
        unmount_ours "$dst"
        sync_changed=1
        if in_init_ns mount -o bind "$src" "$dst" && same_as_mounted "$src" "$dst"; then
            cnt_new=$((cnt_new + 1))
        else
            unmount_ours "$dst"
            cnt_fail=$((cnt_fail + 1))
        fi
    elif awk -v p="$dst" '$5 == p && $4 ~ /thermanull/ { f = 1 } END { exit !f }' \
        "${ROOT}/proc/1/mountinfo" 2>/dev/null; then
        unmount_ours "$dst"
        sync_changed=1
    fi
}

# Make /vendor match ACTIVE_DIR. Files without an active overlay fall back to factory.
# Sets thermal_changed=1 when thermal_core has something new to read.
sync_overlays() {
    cnt_ok=0
    cnt_new=0
    cnt_fail=0
    thermal_changed=0
    use_active=0
    active_is_current && use_active=1
    for f in $THERMAL_CONFS; do
        sync_one "thermal/${f}"
        [ "$sync_changed" -eq 1 ] && thermal_changed=1
    done
    for f in $ATMC_FILES; do
        sync_one "advance_thermal_mitigation/${f}"
    done
}
