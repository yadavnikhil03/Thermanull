#!/system/bin/sh
# Thermanull controller: renders bounded thermal policies and applies runtime settings.
# Threshold rationale is documented in docs/SAFETY.md.

MODDIR="${0%/*}/.."
# shellcheck source=bin/common.sh
. "${0%/*}/common.sh"

LOCK_DIR="${STATE_DIR}/lock"
SYS_THERMAL="${ROOT}/sys/kernel/thermal"
CPUFREQ="${ROOT}/sys/devices/system/cpu/cpufreq"
ATMC_SRC="${MODDIR}/overlays/atmc"

# Bounds are enforced here regardless of what the caller sends
MIN_TJ_C=85
MAX_TJ_C=102
MIN_TPCB_C=53
MAX_TPCB_C=65

die() {
    log_info "ERROR: $*"
    echo "$*" >&2
    exit 1
}

log_diag() {
    [ "$LOG_MODE" = "diagnostic" ] || return 0
    log_info "[diag] $*"
}

# ---------------------------------------------------------------- locking

lock_owner_alive() {
    owner="$(cat "${LOCK_DIR}/pid" 2>/dev/null)"
    [ -n "$owner" ] && grep -q thermanull_ctl "/proc/${owner}/cmdline" 2>/dev/null
}

acquire_lock() {
    mkdir -p "$STATE_DIR"
    tries=0
    while ! mkdir "$LOCK_DIR" 2>/dev/null; do
        tries=$((tries + 1))
        # One second of grace covers the gap between mkdir and writing the pid
        if [ "$tries" -ge 5 ] && ! lock_owner_alive; then
            rm -rf "$LOCK_DIR"
            continue
        fi
        [ "$tries" -ge 50 ] && die "Another Thermanull change is still running"
        sleep 0.2
    done
    echo $$ > "${LOCK_DIR}/pid"
    trap 'rm -rf "$LOCK_DIR"' EXIT
    trap 'exit 1' HUP INT TERM
}

# ---------------------------------------------------------------- small helpers

read_node() {
    # Builtins only: status reads dozens of nodes every few seconds
    node=""
    [ -r "$1" ] && IFS= read -r node < "$1" 2>/dev/null
    printf '%s' "$node"
}

write_node() {
    [ -w "$2" ] || return 0
    echo "$1" > "$2" 2>/dev/null
}

json_str() {
    printf '"%s"' "$(printf '%s' "$1" | tr '\n\r\t' '   ' | sed 's/\\/\\\\/g;s/"/\\"/g')"
}

clamp_int() {
    case "$1" in
        ''|*[!0-9]*|????*) echo "$4"; return ;;
    esac
    # Drop leading zeros so shell arithmetic never sees octal
    val="${1#"${1%%[!0]*}"}"
    val="${val:-0}"
    if [ "$val" -lt "$2" ]; then
        echo "$2"
    elif [ "$val" -gt "$3" ]; then
        echo "$3"
    else
        echo "$val"
    fi
}

# ---------------------------------------------------------------- configuration

use_preset() {
    PRESET="$1"
    CORE_ISOLATE="safe"
    STOP_FRS=1
    ATMC_MODE="turbo"
    CHARGER_GUARD="always"
    PERF_TUNE="balanced"
    case "$1" in
        cooler) TJ_MAX=88; TPCB_TARGET=57 ;;
        balanced) TJ_MAX=95; TPCB_TARGET=60 ;;
        max) TJ_MAX=100; TPCB_TARGET=64; CORE_ISOLATE="relaxed"; PERF_TUNE="snappy" ;;
        stock)
            TJ_MAX=85
            TPCB_TARGET=53
            CORE_ISOLATE="stock"
            STOP_FRS=0
            ATMC_MODE="stock"
            CHARGER_GUARD="stock"
            PERF_TUNE="stock"
            ;;
        *) return 1 ;;
    esac
}

set_key() {
    case "$1" in
        PRESET) PRESET="$2" ;;
        TJ_MAX) TJ_MAX="$2" ;;
        TPCB_TARGET) TPCB_TARGET="$2" ;;
        CORE_ISOLATE) CORE_ISOLATE="$2" ;;
        STOP_FRS) STOP_FRS="$2" ;;
        ATMC_MODE) ATMC_MODE="$2" ;;
        CHARGER_GUARD) CHARGER_GUARD="$2" ;;
        PERF_TUNE) PERF_TUNE="$2" ;;
        LOG_MODE) LOG_MODE="$2" ;;
        *) return 1 ;;
    esac
}

validate_config() {
    TJ_MAX="$(clamp_int "$TJ_MAX" "$MIN_TJ_C" "$MAX_TJ_C" 95)"
    TPCB_TARGET="$(clamp_int "$TPCB_TARGET" "$MIN_TPCB_C" "$MAX_TPCB_C" 60)"
    case "$CORE_ISOLATE" in stock|safe|relaxed) ;; *) CORE_ISOLATE="safe" ;; esac
    case "$STOP_FRS" in 0|1) ;; *) STOP_FRS=1 ;; esac
    case "$ATMC_MODE" in turbo|stock) ;; *) ATMC_MODE="turbo" ;; esac
    case "$CHARGER_GUARD" in always|stock) ;; *) CHARGER_GUARD="always" ;; esac
    case "$PERF_TUNE" in stock|balanced|snappy) ;; *) PERF_TUNE="balanced" ;; esac
    case "$LOG_MODE" in compact|diagnostic) ;; *) LOG_MODE="compact" ;; esac
}

load_config() {
    use_preset balanced
    LOG_MODE="compact"
    if [ -f "$CONF_FILE" ]; then
        while IFS='=' read -r k v; do
            set_key "$k" "$(printf '%s' "$v" | tr -d ' \t\r')"
        done < "$CONF_FILE"
    fi
    # A named preset always means its current definition; only "custom" keeps loose values
    [ "$PRESET" = "custom" ] || use_preset "$PRESET" || use_preset balanced
    validate_config
}

save_config() {
    validate_config
    mkdir -p "$CONF_DIR"
    if ! cat > "${CONF_FILE}.tmp" <<CFG || ! mv "${CONF_FILE}.tmp" "$CONF_FILE"
PRESET=${PRESET}
TJ_MAX=${TJ_MAX}
TPCB_TARGET=${TPCB_TARGET}
CORE_ISOLATE=${CORE_ISOLATE}
STOP_FRS=${STOP_FRS}
ATMC_MODE=${ATMC_MODE}
CHARGER_GUARD=${CHARGER_GUARD}
PERF_TUNE=${PERF_TUNE}
LOG_MODE=${LOG_MODE}
CFG
    then
        die "Could not save settings"
    fi
}

config_json() {
    printf '{"preset":"%s","tj_max":%s,"tpcb_target":%s,"core_isolate":"%s","stop_frs":%s,"atmc_mode":"%s","charger_guard":"%s","perf_tune":"%s","log_mode":"%s"}' \
        "$PRESET" "$TJ_MAX" "$TPCB_TARGET" "$CORE_ISOLATE" "$STOP_FRS" \
        "$ATMC_MODE" "$CHARGER_GUARD" "$PERF_TUNE" "$LOG_MODE"
}

# ---------------------------------------------------------------- policy rendering

# Vendor .conf encoding: printable ASCII 32..122 shifted by (column % 10), mod 91.
# $1 is 1 to encode, -1 to decode.
conf_codec() {
    LC_ALL=C awk -v dir="$1" '
    BEGIN { for (i = 32; i <= 122; i++) ord[sprintf("%c", i)] = i - 32 }
    {
        out = ""
        n = length($0)
        for (i = 1; i <= n; i++) {
            ch = substr($0, i, 1)
            if (ch in ord) ch = sprintf("%c", 32 + (ord[ch] + dir * ((i - 1) % 10) + 91) % 91)
            out = out ch
        }
        print out
    }'
}

# $1 = charger-cooler mode, $2 = charger threshold set (a|b)
render_plain_conf() {
    # d is how far the board target sits above factory (0..12)
    d=$((TPCB_TARGET - 53))

    # CPU clock shelf. Capped so the last performance step ends at 58C shell,
    # leaving room for the 60C backstop below the 63C factory shutdown.
    sh0=$((TPCB_TARGET - 10))
    [ "$sh0" -lt 46 ] && sh0=46
    [ "$sh0" -gt 52 ] && sh0=52
    shelf="[$((sh0))000, $((sh0 + 2))000, $((sh0 + 4))000, $((sh0 + 6))000, 60000]"

    case "$CORE_ISOLATE" in
        stock) iso_thr="[64000, 60000, 60000, 56000]" ;;
        relaxed) iso_thr="[73000, 71000, 69000, 68000]" ;;
        *) iso_thr="[70000, 68000, 66000, 65000]" ;;
    esac

    # Factory charger thresholds, never raised
    case "$2" in
        b) chg_thr="[45000, 48000, 51500, 58000]" ;;
        *) chg_thr="[43000, 45000, 46500, 56000]" ;;
    esac

    cat <<CONF
[policy_type]
# Custom thermal profile
permanent= No

[LTF]
thermal_zone= soc_max
mode= enabled

[vtskin-param]
sensor= vtskin1
mode= disabled

[vtskin-param]
sensor= vtskin2
mode= disabled

[vtskin-param]
sensor= vtskin3
mode= disabled

[vtskin-param]
sensor= vtskin4
mode= disabled

[vtskin-param]
sensor= vtskin5
mode= disabled

[vtskin-param]
sensor= vtskin6
mode= disabled

[vtskin-param]
sensor= vtskin-max
mode= disabled

[mtk-skin-control]
sensor= ap_ntc
max_target_tj= $((TJ_MAX * 1000))
min_target_tj= 60000
trip_tpcb= $((TPCB_TARGET * 1000 - 3000))
target_tpcb= $((TPCB_TARGET * 1000))
atc_mode= disable
polling_time= 1
steady_target_tj= $((TJ_MAX * 1000 - 4000))

[mtk-cpu-table-mapping]
mode= enabled
sensor= shell_max
cluster= 0
threshold= ${shelf}
hysteresis= [2000, 2000, 2000, 2000, 2000]
freq= [2000000, 1900000, 1700000, 1400000, 1200000]

[mtk-cpu-table-mapping]
mode= enabled
sensor= shell_max
cluster= 1
threshold= ${shelf}
hysteresis= [2000, 2000, 2000, 2000, 2000]
freq= [2500000, 2300000, 2100000, 1800000, 1000000]

[mtk-cpu-isolate]
mode= enabled
sensor= ap_ntc
cpu= [cpu4, cpu5, cpu6, cpu7]
threshold= ${iso_thr}
hysteresis= [2000, 2000, 2000, 2000]

[charger-cooler]
mode= $1
sensor= ap_ntc
threshold= ${chg_thr}
hysteresis= [2000, 2000, 2000, 2000]
current= [1800, 1000, 500, 0]

[thermalhal-threshold]
type= SKIN
sensor= shell_max
level= [light, moderate, severe, critical, emergency, shutdown]
threshold= [$((39000 + d * 500)), $((43000 + d * 500)), $((44000 + d * 750)), $((50000 + d * 500)), $((54000 + d * 333)), 63000]
CONF
}

# Build the whole overlay set beside the live one and swap it in only when complete.
generate_active_overlays() {
    new="${ACTIVE_DIR}.new"
    rm -rf "$new"
    if [ "$PRESET" = "stock" ]; then
        # Factory means the phone's own files, not a copy from some other firmware
        rm -rf "$ACTIVE_DIR"
        return 0
    fi
    mkdir -p "${new}/thermal" "${new}/advance_thermal_mitigation" "${new}/.cache" || return 1

    for f in $THERMAL_CONFS; do
        mode="disabled"
        thr="a"
        # Policies whose factory version enables the charger cooler always keep it
        case "$f" in thermal_mtbf.conf|thermal_policy_09.conf|thermal_policy_10.conf) mode="enabled" ;; esac
        case "$f" in thermal_mtbf.conf|thermal_policy_08.conf|thermal_policy_09.conf|thermal_policy_11.conf) thr="b" ;; esac
        [ "$CHARGER_GUARD" = "always" ] && mode="enabled"

        enc="${new}/.cache/${mode}_${thr}"
        if [ ! -f "$enc" ]; then
            render_plain_conf "$mode" "$thr" > "${enc}.plain" || return 1
            conf_codec 1 < "${enc}.plain" > "$enc" || return 1
            # An empty or garbled policy would leave thermal_core without limits
            [ -s "$enc" ] && conf_codec -1 < "$enc" | cmp -s - "${enc}.plain" || return 1
        fi
        cp "$enc" "${new}/thermal/${f}" || return 1
    done
    rm -rf "${new}/.cache"

    if [ "$ATMC_MODE" = "turbo" ]; then
        for f in $ATMC_FILES; do
            cp "${ATMC_SRC}/${f}" "${new}/advance_thermal_mitigation/${f}" || return 1
        done
    fi

    module_prop versionCode > "${new}/.version"
    find "$new" -type d -exec chmod 0755 {} +
    find "$new" -type f -exec chmod 0644 {} +
    chcon -R u:object_r:vendor_configs_file:s0 "$new" 2>/dev/null
    rm -rf "$ACTIVE_DIR"
    mv "$new" "$ACTIVE_DIR"
}

# ---------------------------------------------------------------- runtime

svc_state() {
    getprop "init.svc.$1"
}

# Restart thermal_core and confirm that it stays up
restart_thermal_core() {
    [ -n "$(svc_state thermal_core)" ] || return 0
    stop thermal_core 2>/dev/null
    tries=0
    while [ "$(svc_state thermal_core)" != "stopped" ] && [ "$tries" -lt 10 ]; do
        sleep 0.1
        tries=$((tries + 1))
    done
    start thermal_core 2>/dev/null
    thermal_core_healthy
}

thermal_core_healthy() {
    [ -n "$(svc_state thermal_core)" ] || return 0
    sleep 1
    [ "$(svc_state thermal_core)" = "running" ] || return 1
    sleep 0.5
    [ "$(svc_state thermal_core)" = "running" ]
}

# Factory limiters. Only services this module stopped are ever started again.
sync_services() {
    for svc in frs thermald; do
        if [ "$STOP_FRS" -eq 1 ]; then
            if [ "$(svc_state "$svc")" = "running" ]; then
                stop "$svc" 2>/dev/null
                : > "${STATE_DIR}/stopped_${svc}"
                limits_changed=1
                log_diag "Stopped ${svc}"
            fi
        elif [ -e "${STATE_DIR}/stopped_${svc}" ]; then
            start "$svc" 2>/dev/null
            rm -f "${STATE_DIR}/stopped_${svc}"
            log_diag "Started ${svc}"
        fi
    done
}

soc_is_cool() {
    for tz in "${ROOT}"/sys/class/thermal/thermal_zone*; do
        [ "$(read_node "$tz/type")" = "soc_max" ] || continue
        raw="$(read_node "$tz/temp")"
        case "$raw" in ''|*[!0-9]*) return 1 ;; esac
        [ "$raw" -gt 0 ] && [ "$raw" -lt 70000 ]
        return
    done
    return 1
}

# A limiter that was just stopped can leave its last CPU/GPU cap behind. Lift it, but never
# while hot, and never touch charger, modem, camera, display or unknown coolers.
clear_stale_caps() {
    if ! soc_is_cool; then
        log_diag "Leaving current CPU/GPU caps in place (SoC warm or unreadable)"
        return 0
    fi
    for cdev in "${ROOT}"/sys/class/thermal/cooling_device*; do
        case "$(read_node "$cdev/type")" in
            thermal-cpufreq-*|cpufreq-*|thermal-devfreq-*) write_node 0 "$cdev/cur_state" ;;
        esac
    done
    for pol in "$CPUFREQ"/policy*; do
        hw_max="$(read_node "$pol/cpuinfo_max_freq")"
        [ -n "$hw_max" ] && write_node "$hw_max" "$pol/scaling_max_freq"
    done
}

# Remember the kernel's own value the first time a node is changed in this boot
tune_node() {
    saved="${STATE_DIR}/orig_$(echo "$2" | tr '/' '_')"
    [ -w "$2" ] || return 0
    [ -e "$saved" ] || read_node "$2" > "$saved"
    write_node "$1" "$2"
}

restore_node() {
    saved="${STATE_DIR}/orig_$(echo "$1" | tr '/' '_')"
    [ -s "$saved" ] && write_node "$(cat "$saved")" "$1"
    return 0
}

sync_scheduler() {
    for pol in "$CPUFREQ"/policy*; do
        up="$pol/sugov_ext/up_rate_limit_us"
        down="$pol/sugov_ext/down_rate_limit_us"
        case "$PERF_TUNE" in
            balanced) tune_node 500 "$up"; tune_node 20000 "$down" ;;
            snappy) tune_node 0 "$up"; tune_node 40000 "$down" ;;
            stock) restore_node "$up"; restore_node "$down" ;;
        esac
    done
}

write_targets() {
    write_node "MAX_TTJ $1 $1 $1" "${SYS_THERMAL}/max_ttj"
    write_node "TTJ $1 $1 $1" "${SYS_THERMAL}/ttj"
    write_node "MIN_TTJ $2" "${SYS_THERMAL}/min_ttj"
    write_node "$3" "${SYS_THERMAL}/target_tpcb"
}

sync_targets() {
    if [ "$PRESET" != "stock" ]; then
        : > "${STATE_DIR}/tuned"
        write_targets $((TJ_MAX * 1000)) 60000 $((TPCB_TARGET * 1000))
    elif [ -e "${STATE_DIR}/tuned" ]; then
        # Undo what this boot changed; a boot that starts in Stock is left untouched
        write_targets 85000 50000 53000
        rm -f "${STATE_DIR}/tuned"
    fi
}

log_snapshot() {
    log_diag "ttj=[$(read_node "${SYS_THERMAL}/ttj")] tpcb=[$(read_node "${SYS_THERMAL}/target_tpcb")] frs=$(svc_state frs) thermald=$(svc_state thermald) thermal_core=$(svc_state thermal_core)"
}

# Anything unexpected ends here: factory files, factory targets, factory services
fall_back_to_stock() {
    use_preset stock
    save_config
    rm -rf "$ACTIVE_DIR" "${ACTIVE_DIR}.new"
    sync_overlays
    restart_thermal_core
    sync_services
    sync_scheduler
    sync_targets
    die "$1; returned to factory limits"
}

# Caller holds the lock and has loaded the config
apply_config() {
    limits_changed=0
    generate_active_overlays || fall_back_to_stock "Could not build thermal policies"
    sync_overlays
    log_diag "Overlays: new=${cnt_new} present=${cnt_ok} failed=${cnt_fail}"

    if [ "$thermal_changed" -eq 1 ]; then
        limits_changed=1
        restart_thermal_core || fall_back_to_stock "thermal_core rejected the profile"
    elif [ "$(svc_state thermal_core)" = "stopped" ]; then
        start thermal_core 2>/dev/null
        thermal_core_healthy || fall_back_to_stock "thermal_core is not running"
    fi

    sync_services
    if [ "$PRESET" != "stock" ] && [ "$limits_changed" -eq 1 ]; then
        clear_stale_caps
    fi
    sync_scheduler
    sync_targets
    log_info "Applied preset=${PRESET} tj=${TJ_MAX}C pcb=${TPCB_TARGET}C isolate=${CORE_ISOLATE} stop_frs=${STOP_FRS} atmc=${ATMC_MODE} charger=${CHARGER_GUARD} perf=${PERF_TUNE}"
    log_snapshot
}

# ---------------------------------------------------------------- commands

cmd_boot() {
    waited=0
    while [ "$(getprop sys.boot_completed)" != "1" ]; do
        # Leave the boot-loop counter set so repeated failures disable the module
        [ "$waited" -ge 600 ] && die "Android did not finish booting; nothing applied"
        sleep 2
        waited=$((waited + 2))
    done
    rm -f "$BOOT_PENDING"
    sleep 4
    cmd_apply
}

cmd_apply() {
    reason="$(check_device)" || die "$reason"
    acquire_lock
    load_config
    apply_config
}

cmd_preset() {
    reason="$(check_device)" || die "$reason"
    case "$1" in
        cooler|balanced|max|stock) ;;
        *) die "Unknown preset '$1'" ;;
    esac
    acquire_lock
    load_config
    use_preset "$1"
    save_config
    apply_config
    echo "OK preset=${PRESET}"
}

cmd_set() {
    [ $# -gt 0 ] || die "Nothing to set"
    reason="$(check_device)" || die "$reason"
    acquire_lock
    load_config
    only_log=1
    for kv in "$@"; do
        case "$kv" in
            PRESET=*) die "Use the preset command to change presets" ;;
            TJ_MAX=|TPCB_TARGET=|TJ_MAX=*[!0-9]*|TPCB_TARGET=*[!0-9]*) die "Not a whole number: '$kv'" ;;
            *=*) set_key "${kv%%=*}" "${kv#*=}" || die "Unknown setting '${kv%%=*}'" ;;
            *) die "Expected KEY=VALUE, got '$kv'" ;;
        esac
        case "$kv" in
            LOG_MODE=*) ;;
            *) only_log=0; PRESET="custom" ;;
        esac
    done
    save_config
    if [ "$only_log" -eq 1 ]; then
        log_info "Log mode set to ${LOG_MODE}"
        log_snapshot
        echo "OK log_mode=${LOG_MODE}"
        return 0
    fi
    apply_config
    echo "OK preset=${PRESET} tj=${TJ_MAX}C pcb=${TPCB_TARGET}C"
}

cmd_get_logs() {
    if [ -s "$LOGFILE" ]; then
        tail -n 150 "$LOGFILE"
    else
        echo "No logs recorded yet."
    fi
}

cmd_clear_logs() {
    rm -f "$LOGFILE"
    log_info "Logs cleared"
    echo "OK"
}

cmd_get_config() {
    load_config
    printf '{"version":%s,"config":%s}\n' "$(json_str "$(module_prop version)")" "$(config_json)"
}

# Lets a developer inspect the exact policy text without applying it
cmd_render() {
    load_config
    [ -z "$1" ] || use_preset "$1" || die "Unknown preset '$1'"
    [ "$PRESET" = "stock" ] && die "Stock uses the phone's own policies"
    render_plain_conf enabled a
}

cmd_status() {
    load_config

    mgr="Unknown"
    if [ -d "${ROOT}/data/adb/ap" ]; then
        mgr="APatch"
    elif [ -d "${ROOT}/data/adb/ksu" ]; then
        mgr="KernelSU"
    elif [ -d "${ROOT}/data/adb/magisk" ]; then
        mgr="Magisk"
    fi

    total_cnt=0
    active_cnt=0
    for src in "$ACTIVE_DIR"/thermal/*.conf "$ACTIVE_DIR"/advance_thermal_mitigation/*.json; do
        dst="${VENDOR_ETC}${src#"$ACTIVE_DIR"}"
        [ -f "$src" ] && [ -e "$dst" ] || continue
        total_cnt=$((total_cnt + 1))
        same_as_mounted "$src" "$dst" && active_cnt=$((active_cnt + 1))
    done

    # Empty string means "no reading"; never report a made-up 0.0
    hal_vals="$(dumpsys thermalservice 2>/dev/null | awk '
        /Current temperatures from HAL:/ { in_hal = 1; next }
        /Current cooling devices/ { in_hal = 0 }
        in_hal && /mValue=/ {
            val = $0; sub(/^.*mValue=/, "", val); sub(/,.*$/, "", val)
            name = $0; sub(/^.*mName=/, "", name); sub(/[,}].*$/, "", name)
            t[name] = sprintf("%.1f", val + 0)
        }
        END { printf "%s|%s|%s|%s\n", t["CPU"], t["GPU"], t["SKIN"], t["BATTERY"] }
    ')"
    IFS='|' read -r t_cpu t_gpu t_skin t_bat <<VALS
$hal_vals
VALS

    soc_max_mode="unknown"
    for tz in "${ROOT}"/sys/class/thermal/thermal_zone*; do
        if [ "$(read_node "$tz/type")" = "soc_max" ]; then
            soc_max_mode="$(read_node "$tz/mode")"
            break
        fi
    done
    tc="$(svc_state thermal_core)"
    guards_ok=false
    [ "$tc" = "running" ] && [ "$soc_max_mode" = "enabled" ] && guards_ok=true

    cat <<JSON
{
  "version": $(json_str "$(module_prop version)"),
  "manager": "$mgr",
  "overlays_active": ${active_cnt},
  "overlays_total": ${total_cnt},
  "config": $(config_json),
  "services": {
    "frs": $(json_str "$(svc_state frs)"),
    "thermald": $(json_str "$(svc_state thermald)"),
    "thermal_core": $(json_str "$tc")
  },
  "temps": {
    "cpu": "${t_cpu}",
    "gpu": "${t_gpu}",
    "skin": "${t_skin}",
    "battery": "${t_bat}"
  },
  "safeguards": {
    "ok": ${guards_ok},
    "soc_max_mode": $(json_str "$soc_max_mode")
  }
}
JSON
}

case "$1" in
    boot) cmd_boot ;;
    apply) cmd_apply ;;
    preset) cmd_preset "$2" ;;
    set) shift; cmd_set "$@" ;;
    get_config) cmd_get_config ;;
    get_logs) cmd_get_logs ;;
    clear_logs) cmd_clear_logs ;;
    render) cmd_render "$2" ;;
    status) cmd_status ;;
    *)
        echo "Usage: $0 {boot|apply|preset <cooler|balanced|max|stock>|set KEY=VALUE...|status|get_config|get_logs|clear_logs|render [preset]}" >&2
        exit 1
        ;;
esac
