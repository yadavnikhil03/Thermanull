#!/system/bin/sh
# Bounded thermal config and runtime controller

MODDIR="${0%/*}/.."
case "$MODDIR" in
    /data/adb/modules/*) ;;
    *)
        if [ -d "/data/adb/modules/thermanull" ]; then
            MODDIR="/data/adb/modules/thermanull"
        fi
        ;;
esac

# Prepend root manager bins cleanly across Magisk, KernelSU, and APatch
for extra_bin in /data/adb/ap/bin /data/adb/ksu/bin /data/adb/magisk /system/bin /vendor/bin; do
    if [ -d "$extra_bin" ]; then
        case ":$PATH:" in
            *":$extra_bin:"*) ;;
            *) PATH="${extra_bin}:${PATH}" ;;
        esac
    fi
done
export PATH

CONF_DIR="/data/adb/thermanull"
CONF_FILE="${CONF_DIR}/config.prop"
ACTIVE_DIR="${CONF_DIR}/active"
LOGFILE="/data/local/tmp/thermanull.log"
LOCK_DIR="/dev/.thermanull_lock"

# Enforce safe bounds regardless of caller input
MIN_TJ_C=85
MAX_TJ_C=102
MIN_TPCB_C=53
MAX_TPCB_C=65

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

init_log() {
    mkdir -p /data/local/tmp 2>/dev/null
    if [ ! -e /dev/.thermanull_log_init ]; then
        : > "$LOGFILE"
        chmod 0644 "$LOGFILE" 2>/dev/null
        : > /dev/.thermanull_log_init
    fi
}

log_info() {
    init_log
    echo "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null) | $*" >> "$LOGFILE"
}

log_diag() {
    [ "${LOG_MODE:-compact}" = "diagnostic" ] || return 0
    log_info "[diag] $*"
}

acquire_lock() {
    tries=0
    while ! mkdir "$LOCK_DIR" 2>/dev/null; do
        tries=$((tries + 1))
        [ "$tries" -ge 30 ] && break
        sleep 0.2
    done
}

release_lock() {
    rmdir "$LOCK_DIR" 2>/dev/null
}

read_node_into() {
    _out_var="$1"
    _path="$2"
    _val=""
    if [ -r "$_path" ]; then
        IFS= read -r _val < "$_path" 2>/dev/null || true
        _val="${_val#"${_val%%[![:space:]]*}"}"
        _val="${_val%"${_val##*[![:space:]]}"}"
    fi
    eval "$_out_var=\$_val"
}

read_node() {
    read_node_into _rn "$1"
    printf '%s' "$_rn"
}

json_escape() {
    case "$1" in
        *'"'*|*'\'*|*[[:cntrl:]]*)
            printf '%s' "$1" | tr '\n\r\t' '   ' | sed 's/\\/\\\\/g;s/"/\\"/g'
            ;;
        *)
            printf '%s' "$1"
            ;;
    esac
}

clamp_int() {
    val="$1"
    lo="$2"
    hi="$3"
    def="$4"
    case "$val" in
        ''|*[!0-9-]*) echo "$def"; return ;;
    esac
    if [ "$val" -lt "$lo" ] 2>/dev/null; then
        echo "$lo"
    elif [ "$val" -gt "$hi" ] 2>/dev/null; then
        echo "$hi"
    else
        echo "$val"
    fi
}

set_preset_defaults() {
    case "$1" in
        cooler)
            PRESET="cooler"
            TJ_MAX=88
            TPCB_TARGET=57
            CORE_ISOLATE="safe"
            STOP_FRS=1
            ATMC_MODE="turbo"
            CHARGER_GUARD="always"
            PERF_TUNE="balanced"
            ;;
        max)
            PRESET="max"
            TJ_MAX=100
            TPCB_TARGET=64
            CORE_ISOLATE="relaxed"
            STOP_FRS=1
            ATMC_MODE="turbo"
            CHARGER_GUARD="always"
            PERF_TUNE="snappy"
            ;;
        stock)
            PRESET="stock"
            TJ_MAX=85
            TPCB_TARGET=53
            CORE_ISOLATE="stock"
            STOP_FRS=0
            ATMC_MODE="stock"
            CHARGER_GUARD="stock"
            PERF_TUNE="stock"
            ;;
        balanced|*)
            PRESET="balanced"
            TJ_MAX=95
            TPCB_TARGET=60
            CORE_ISOLATE="safe"
            STOP_FRS=1
            ATMC_MODE="turbo"
            CHARGER_GUARD="always"
            PERF_TUNE="balanced"
            ;;
    esac
}

load_config() {
    set_preset_defaults "balanced"
    LOG_MODE="compact"

    if [ -f "$CONF_FILE" ]; then
        while IFS='=' read -r k v; do
            k="${k#"${k%%[![:space:]]*}"}"
            k="${k%"${k##*[![:space:]]}"}"
            v="${v#"${v%%[![:space:]]*}"}"
            v="${v%"${v##*[![:space:]]}"}"
            case "$k" in
                ''|\#*) continue ;;
                PRESET) PRESET="$v" ;;
                TJ_MAX) TJ_MAX="$v" ;;
                TPCB_TARGET) TPCB_TARGET="$v" ;;
                CORE_ISOLATE) CORE_ISOLATE="$v" ;;
                STOP_FRS) STOP_FRS="$v" ;;
                ATMC_MODE) ATMC_MODE="$v" ;;
                CHARGER_GUARD) CHARGER_GUARD="$v" ;;
                PERF_TUNE) PERF_TUNE="$v" ;;
                LOG_MODE) LOG_MODE="$v" ;;
            esac
        done < "$CONF_FILE"
    fi

    validate_config
}

validate_config() {
    case "$PRESET" in
        cooler|balanced|max|stock|custom) ;;
        *) PRESET="balanced" ;;
    esac
    TJ_MAX="$(clamp_int "$TJ_MAX" "$MIN_TJ_C" "$MAX_TJ_C" 95)"
    TPCB_TARGET="$(clamp_int "$TPCB_TARGET" "$MIN_TPCB_C" "$MAX_TPCB_C" 60)"
    case "$CORE_ISOLATE" in
        stock|safe|relaxed) ;;
        *) CORE_ISOLATE="safe" ;;
    esac
    case "$STOP_FRS" in
        0|1) ;;
        *) STOP_FRS=1 ;;
    esac
    case "$ATMC_MODE" in
        turbo|stock) ;;
        *) ATMC_MODE="turbo" ;;
    esac
    case "$CHARGER_GUARD" in
        always|stock) ;;
        *) CHARGER_GUARD="always" ;;
    esac
    case "$PERF_TUNE" in
        stock|balanced|snappy) ;;
        *) PERF_TUNE="balanced" ;;
    esac
    case "$LOG_MODE" in
        compact|diagnostic) ;;
        *) LOG_MODE="compact" ;;
    esac
}

write_webroot_config() {
    [ -d "${MODDIR}/webroot" ] || return 0
    _ver="v1.0.0"
    if [ -r "${MODDIR}/module.prop" ]; then
        while IFS='=' read -r _mk _mv; do
            if [ "$_mk" = "version" ]; then
                _mv="${_mv%"${_mv##*[![:space:]]}"}"
                [ -n "$_mv" ] && _ver="$_mv"
                break
            fi
        done < "${MODDIR}/module.prop"
    fi
    cat > "${MODDIR}/webroot/config.json.tmp" <<EOF
{"version":"${_ver}","config":{"preset":"${PRESET}","tj_max":${TJ_MAX},"tpcb_target":${TPCB_TARGET},"core_isolate":"${CORE_ISOLATE}","stop_frs":${STOP_FRS},"atmc_mode":"${ATMC_MODE}","charger_guard":"${CHARGER_GUARD}","perf_tune":"${PERF_TUNE}","log_mode":"${LOG_MODE}"}}
EOF
    mv "${MODDIR}/webroot/config.json.tmp" "${MODDIR}/webroot/config.json" 2>/dev/null
    chmod 0644 "${MODDIR}/webroot/config.json" 2>/dev/null
}

save_config() {
    validate_config
    mkdir -p "$CONF_DIR" 2>/dev/null
    cat > "${CONF_FILE}.tmp" <<EOF
PRESET=${PRESET}
TJ_MAX=${TJ_MAX}
TPCB_TARGET=${TPCB_TARGET}
CORE_ISOLATE=${CORE_ISOLATE}
STOP_FRS=${STOP_FRS}
ATMC_MODE=${ATMC_MODE}
CHARGER_GUARD=${CHARGER_GUARD}
PERF_TUNE=${PERF_TUNE}
LOG_MODE=${LOG_MODE}
EOF
    mv "${CONF_FILE}.tmp" "$CONF_FILE"
    chmod 0644 "$CONF_FILE" 2>/dev/null
    write_webroot_config
}

# Vendor .conf cipher: shift ASCII 32..122 by +(col % 10) mod 91
encrypt_conf_stream() {
    /system/bin/awk '
    BEGIN {
        for (i = 32; i <= 122; i++) ord[sprintf("%c", i)] = i
        for (i = 0; i < 91; i++) chr[i] = sprintf("%c", 32 + i)
    }
    {
        out = ""
        n = length($0)
        for (i = 1; i <= n; i++) {
            ch = substr($0, i, 1)
            if (ch in ord) {
                out = out chr[(ord[ch] - 32 + ((i - 1) % 10)) % 91]
            } else {
                out = out ch
            }
        }
        print out
    }'
}

render_plain_conf() {
    fname="$1"
    tj_max_mc=$((TJ_MAX * 1000))
    tj_min_c=$((TJ_MAX - 9))
    [ "$tj_min_c" -lt 76 ] && tj_min_c=76
    tj_min_mc=$((tj_min_c * 1000))
    tj_steady_c=$((TJ_MAX - 4))
    [ "$tj_steady_c" -lt 78 ] && tj_steady_c=78
    tj_steady_mc=$((tj_steady_c * 1000))

    tpcb_mc=$((TPCB_TARGET * 1000))
    tpcb_trip_c=$((TPCB_TARGET - 3))
    [ "$tpcb_trip_c" -lt 50 ] && tpcb_trip_c=50
    tpcb_trip_mc=$((tpcb_trip_c * 1000))

    # High-temp clock shelf starts above normal skin range (default >=50C shell)
    sh0=$((TPCB_TARGET - 10))
    [ "$sh0" -lt 46 ] && sh0=46
    sh1=$((sh0 + 2))
    sh2=$((sh0 + 4))
    sh3=$((sh0 + 6))

    case "$CORE_ISOLATE" in
        stock)   iso_thr="[64000, 60000, 60000, 56000]" ;;
        relaxed) iso_thr="[73000, 71000, 69000, 68000]" ;;
        safe|*)  iso_thr="[70000, 68000, 66000, 65000]" ;;
    esac

    chg_mode="disabled"
    if [ "$CHARGER_GUARD" = "always" ]; then
        chg_mode="enabled"
    else
        case "$fname" in
            thermal_mtbf.conf|thermal_policy_09.conf|thermal_policy_10.conf) chg_mode="enabled" ;;
        esac
    fi
    case "$fname" in
        thermal_mtbf.conf|thermal_policy_09.conf)
            chg_thr="[45000, 48000, 51500, 58000]" ;;
        *)
            chg_thr="[44000, 46500, 49000, 56500]" ;;
    esac

    # Match Android ThermalHAL SKIN levels to selected PCB limit
    hal_light=$(( (TPCB_TARGET - 14) * 1000 ))
    hal_mod=$(( (TPCB_TARGET - 10) * 1000 ))
    hal_sev=$(( (TPCB_TARGET - 6) * 1000 ))
    hal_crit=$(( (TPCB_TARGET - 2) * 1000 ))
    hal_emerg=$(( (TPCB_TARGET + 2) * 1000 ))
    hal_shut=$(( (TPCB_TARGET + 10) * 1000 ))

    cat <<EOF
[policy_type]
# Custom thermal profile (HW_protection=enabled)
permanent= No

[LTF]
thermal_zone= soc_max
mode= enabled

[LTF-disable-throttling]
# Keep SW shutdown and 119C LVTS HW reboot protections active
HW_protection= enabled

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
max_target_tj= ${tj_max_mc}
min_target_tj= ${tj_min_mc}
trip_tpcb= ${tpcb_trip_mc}
target_tpcb= ${tpcb_mc}
atc_mode= disable
polling_time= 1
steady_target_tj= ${tj_steady_mc}

[mtk-cpu-table-mapping]
mode= enabled
sensor= shell_max
cluster= 0
threshold= [${sh0}000, ${sh1}000, ${sh2}000, ${sh3}000]
hysteresis= [2000, 2000, 2000, 2000]
freq= [2000000, 1900000, 1700000, 1400000]

[mtk-cpu-table-mapping]
mode= enabled
sensor= shell_max
cluster= 1
threshold= [${sh0}000, ${sh1}000, ${sh2}000, ${sh3}000]
hysteresis= [2000, 2000, 2000, 2000]
freq= [2500000, 2300000, 2100000, 1800000]

[mtk-cpu-isolate]
mode= enabled
sensor= ap_ntc
cpu= [cpu4, cpu5, cpu6, cpu7]
threshold= ${iso_thr}
hysteresis= [2000, 2000, 2000, 2000]

[charger-cooler]
mode= ${chg_mode}
sensor= ap_ntc
threshold= ${chg_thr}
hysteresis= [2000, 2000, 2000, 2000]
current= [1800, 1000, 500, 0]

[thermalhal-threshold]
type= SKIN
sensor= shell_max
level= [light, moderate, severe, critical, emergency, shutdown]
threshold= [${hal_light}, ${hal_mod}, ${hal_sev}, ${hal_crit}, ${hal_emerg}, ${hal_shut}]
EOF
}

render_turbo_atmc_json() {
    cat <<'EOF'
{
    "version": 2,
    "scenes_config": [
        {
            "scene": "default_scene",
            "level_configs": [
                {
                    "level": 4,
                    "unit_configs": {
                        "cpu": 0,
                        "gpu": 0,
                        "thermal_disable": 1
                    }
                },
                {
                    "level": 13,
                    "unit_configs": {
                        "wifi_ap_temperature": 1
                    }
                }
            ]
        },
        {
            "scene": "game",
            "level_configs": [
                {
                    "level": 4,
                    "unit_configs": {
                        "cpu": 0,
                        "gpu": 0,
                        "thermal_disable": 1
                    }
                }
            ]
        },
        {
            "scene": "game_performance",
            "level_configs": [
                {
                    "level": 4,
                    "unit_configs": {
                        "cpu": 0,
                        "gpu": 0,
                        "thermal_disable": 1
                    }
                }
            ]
        },
        {
            "scene": "ntcamera_video_recording",
            "level_configs": [
                {
                    "level": 14,
                    "unit_configs": {
                        "disableCamera": 1
                    }
                }
            ]
        }
    ],
    "apps_config": [],
    "buffer_rate_config": []
}
EOF
}

generate_active_overlays() {
    mkdir -p "${ACTIVE_DIR}/thermal" "${ACTIVE_DIR}/advance_thermal_mitigation" 2>/dev/null

    if [ "$PRESET" = "stock" ] && [ -d "${MODDIR}/defaults/stock/thermal" ]; then
        for f in $THERMAL_CONFS; do
            if [ -f "${MODDIR}/defaults/stock/thermal/${f}" ]; then
                cp -f "${MODDIR}/defaults/stock/thermal/${f}" "${ACTIVE_DIR}/thermal/${f}.tmp"
                mv "${ACTIVE_DIR}/thermal/${f}.tmp" "${ACTIVE_DIR}/thermal/${f}"
            fi
        done
    else
        # Render unique charger/threshold permutations once instead of running awk 15 times
        enc_es="${ACTIVE_DIR}/thermal/.cache_es"
        enc_em="${ACTIVE_DIR}/thermal/.cache_em"
        enc_ds="${ACTIVE_DIR}/thermal/.cache_ds"

        old_chg="$CHARGER_GUARD"
        CHARGER_GUARD="always"
        render_plain_conf "thermal.conf" | encrypt_conf_stream > "$enc_es"
        render_plain_conf "thermal_mtbf.conf" | encrypt_conf_stream > "$enc_em"
        if [ "$old_chg" != "always" ]; then
            CHARGER_GUARD="stock"
            render_plain_conf "thermal.conf" | encrypt_conf_stream > "$enc_ds"
        fi
        CHARGER_GUARD="$old_chg"

        for f in $THERMAL_CONFS; do
            case "$f" in
                thermal_mtbf.conf|thermal_policy_09.conf) src_tpl="$enc_em" ;;
                thermal_policy_10.conf) src_tpl="$enc_es" ;;
                *)
                    if [ "$CHARGER_GUARD" = "always" ]; then
                        src_tpl="$enc_es"
                    else
                        src_tpl="$enc_ds"
                    fi
                    ;;
            esac
            cp -f "$src_tpl" "${ACTIVE_DIR}/thermal/${f}.tmp"
            mv "${ACTIVE_DIR}/thermal/${f}.tmp" "${ACTIVE_DIR}/thermal/${f}"
        done
        rm -f "$enc_es" "$enc_em" "$enc_ds" 2>/dev/null
    fi

    if [ "$ATMC_MODE" = "stock" ] && [ -d "${MODDIR}/defaults/stock/advance_thermal_mitigation" ]; then
        for jf in atmc.json atmc_ind.json; do
            if [ -f "${MODDIR}/defaults/stock/advance_thermal_mitigation/${jf}" ]; then
                cp -f "${MODDIR}/defaults/stock/advance_thermal_mitigation/${jf}" "${ACTIVE_DIR}/advance_thermal_mitigation/${jf}.tmp"
                mv "${ACTIVE_DIR}/advance_thermal_mitigation/${jf}.tmp" "${ACTIVE_DIR}/advance_thermal_mitigation/${jf}"
            fi
        done
    else
        atmc_tpl="${ACTIVE_DIR}/advance_thermal_mitigation/.cache_atmc"
        render_turbo_atmc_json > "$atmc_tpl"
        for jf in atmc.json atmc_ind.json; do
            cp -f "$atmc_tpl" "${ACTIVE_DIR}/advance_thermal_mitigation/${jf}.tmp"
            mv "${ACTIVE_DIR}/advance_thermal_mitigation/${jf}.tmp" "${ACTIVE_DIR}/advance_thermal_mitigation/${jf}"
        done
        rm -f "$atmc_tpl" 2>/dev/null
    fi

    chmod 0755 "$ACTIVE_DIR" "${ACTIVE_DIR}/thermal" "${ACTIVE_DIR}/advance_thermal_mitigation" 2>/dev/null
    chmod 0644 "${ACTIVE_DIR}/thermal"/*.conf "${ACTIVE_DIR}/advance_thermal_mitigation"/*.json 2>/dev/null
    chcon -R u:object_r:vendor_configs_file:s0 "$ACTIVE_DIR" 2>/dev/null
}

# Unmount only module-owned binds in PID 1 so overlay stacks don't duplicate
unmount_thermanull_binds() {
    dst="$1"
    tries=0
    while [ "$tries" -lt 2 ]; do
        has_bind="$(/system/bin/awk -v p="$dst" '$5 == p && ($4 ~ /thermanull/) { print 1; exit }' /proc/1/mountinfo 2>/dev/null)"
        [ "$has_bind" = "1" ] || break
        nsenter -t 1 -m -- umount "$dst" 2>/dev/null || umount "$dst" 2>/dev/null || break
        tries=$((tries + 1))
    done
}

sync_bind_mounts() {
    mounted_now=0
    already_ok=0
    rebound_thermal=0

    for sub in thermal advance_thermal_mitigation; do
        src_dir="${ACTIVE_DIR}/${sub}"
        dst_dir="/vendor/etc/${sub}"
        [ -d "$src_dir" ] && [ -d "$dst_dir" ] || continue
        for src in "$src_dir"/*; do
            [ -f "$src" ] || continue
            name="${src##*/}"
            dst="${dst_dir}/${name}"
            [ -e "$dst" ] || continue
            if cmp -s "$src" "$dst" 2>/dev/null; then
                already_ok=$((already_ok + 1))
                continue
            fi
            unmount_thermanull_binds "$dst"
            chcon u:object_r:vendor_configs_file:s0 "$src" 2>/dev/null
            if nsenter -t 1 -m -- mount -o bind "$src" "$dst" 2>/dev/null || mount -o bind "$src" "$dst" 2>/dev/null; then
                if cmp -s "$src" "$dst" 2>/dev/null; then
                    mounted_now=$((mounted_now + 1))
                    [ "$sub" = "thermal" ] && rebound_thermal=1
                fi
            fi
        done
    done
    log_diag "Mount sync: matched=${already_ok}, rebound=${mounted_now}, reload_tc=${rebound_thermal}"
}

apply_runtime_settings() {
    force_tc_reload="${1:-0}"
    quick_mode="${2:-0}"

    for svc in frs thermald; do
        cur_svc="$(getprop "init.svc.${svc}")"
        [ -n "$cur_svc" ] || continue
        if [ "$STOP_FRS" -eq 1 ]; then
            if [ "$cur_svc" != "stopped" ]; then
                stop "$svc" 2>/dev/null
                log_diag "Stopped service ${svc}"
            fi
        else
            if [ "$cur_svc" != "running" ]; then
                start "$svc" 2>/dev/null
                log_diag "Started stock service ${svc}"
            fi
        fi
    done

    # Keep thermal_core running; restart only on .conf mount change or explicit reload
    if [ "$rebound_thermal" -eq 1 ] || [ "$force_tc_reload" -eq 1 ]; then
        stop thermal_core 2>/dev/null
        tc_wait=0
        while [ "$(getprop init.svc.thermal_core)" != "stopped" ] && [ "$tc_wait" -lt 8 ]; do
            sleep 0.1
            tc_wait=$((tc_wait + 1))
        done
        start thermal_core 2>/dev/null
        if [ "$quick_mode" -eq 1 ]; then
            sleep 0.35
        else
            sleep 1.5
        fi
    elif [ "$(getprop init.svc.thermal_core)" != "running" ]; then
        start thermal_core 2>/dev/null
        if [ "$quick_mode" -eq 1 ]; then
            sleep 0.35
        else
            sleep 1.5
        fi
    fi

    tj_max_mc=$((TJ_MAX * 1000))
    tj_min_c=$((TJ_MAX - 9))
    [ "$tj_min_c" -lt 76 ] && tj_min_c=76
    tj_min_mc=$((tj_min_c * 1000))
    tpcb_mc=$((TPCB_TARGET * 1000))

    if [ -d /sys/kernel/thermal ]; then
        [ -w /sys/kernel/thermal/max_ttj ] && echo "MAX_TTJ ${tj_max_mc} ${tj_max_mc} ${tj_max_mc}" > /sys/kernel/thermal/max_ttj 2>/dev/null
        [ -w /sys/kernel/thermal/ttj ] && echo "TTJ ${tj_max_mc} ${tj_max_mc} ${tj_max_mc}" > /sys/kernel/thermal/ttj 2>/dev/null
        if [ "$PRESET" = "stock" ]; then
            [ -w /sys/kernel/thermal/min_ttj ] && echo "MIN_TTJ 50000" > /sys/kernel/thermal/min_ttj 2>/dev/null
        else
            [ -w /sys/kernel/thermal/min_ttj ] && echo "MIN_TTJ ${tj_min_mc}" > /sys/kernel/thermal/min_ttj 2>/dev/null
        fi
        [ -w /sys/kernel/thermal/target_tpcb ] && echo "$tpcb_mc" > /sys/kernel/thermal/target_tpcb 2>/dev/null
    fi

    # Leave charger/battery coolers intact for charging safety
    for cdev in /sys/class/thermal/cooling_device*; do
        [ -d "$cdev" ] || continue
        read_node_into ctype "$cdev/type"
        case "$ctype" in
            *charger*|*battery*) continue ;;
        esac
        read_node_into ccur "$cdev/cur_state"
        if [ -n "$ccur" ] && [ "$ccur" -gt 0 ] 2>/dev/null && [ -w "$cdev/cur_state" ]; then
            echo 0 > "$cdev/cur_state" 2>/dev/null
            log_diag "Reset cooler ${ctype}: ${ccur} -> 0"
        fi
    done

    # Keep sugov_ext governor so idle clocks stay low
    for pol in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$pol" ] || continue
        read_node_into max_hw "$pol/cpuinfo_max_freq"
        [ -n "$max_hw" ] && [ -w "$pol/scaling_max_freq" ] && echo "$max_hw" > "$pol/scaling_max_freq" 2>/dev/null
        case "$PERF_TUNE" in
            balanced)
                [ -w "$pol/sugov_ext/up_rate_limit_us" ] && echo 500 > "$pol/sugov_ext/up_rate_limit_us" 2>/dev/null
                [ -w "$pol/sugov_ext/down_rate_limit_us" ] && echo 20000 > "$pol/sugov_ext/down_rate_limit_us" 2>/dev/null
                ;;
            snappy)
                [ -w "$pol/sugov_ext/up_rate_limit_us" ] && echo 0 > "$pol/sugov_ext/up_rate_limit_us" 2>/dev/null
                [ -w "$pol/sugov_ext/down_rate_limit_us" ] && echo 40000 > "$pol/sugov_ext/down_rate_limit_us" 2>/dev/null
                ;;
            stock)
                [ -w "$pol/sugov_ext/up_rate_limit_us" ] && echo 1000 > "$pol/sugov_ext/up_rate_limit_us" 2>/dev/null
                [ -w "$pol/sugov_ext/down_rate_limit_us" ] && echo 1000 > "$pol/sugov_ext/down_rate_limit_us" 2>/dev/null
                ;;
        esac
    done

    log_info "Applied preset=${PRESET} tj=${TJ_MAX}C pcb=${TPCB_TARGET}C isolate=${CORE_ISOLATE} frs_stop=${STOP_FRS} atmc=${ATMC_MODE} chg=${CHARGER_GUARD} perf=${PERF_TUNE}"
    if [ "$LOG_MODE" = "diagnostic" ]; then
        log_diag "thermal_intf: ttj=[$(read_node /sys/kernel/thermal/ttj)] tpcb=[$(read_node /sys/kernel/thermal/target_tpcb)]"
        log_diag "services: frs=$(getprop init.svc.frs) thermald=$(getprop init.svc.thermald) thermal_core=$(getprop init.svc.thermal_core)"
    fi
}

cmd_apply() {
    force_reload="${1:-0}"
    quick_mode="${2:-0}"
    acquire_lock
    load_config
    save_config
    generate_active_overlays
    rebound_thermal=0
    sync_bind_mounts
    apply_runtime_settings "$force_reload" "$quick_mode"
    release_lock
}

cmd_boot() {
    boot_wait=0
    while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$boot_wait" -lt 120 ]; do
        sleep 2
        boot_wait=$((boot_wait + 2))
    done
    sleep 4

    waited=0
    while [ ! -e /sys/kernel/thermal/ttj ] && [ "$waited" -lt 30 ]; do
        sleep 1
        waited=$((waited + 1))
    done

    cmd_apply 0 0
    if [ "$LOG_MODE" = "diagnostic" ]; then
        log_diag "thermal_intf: ttj=[$(read_node /sys/kernel/thermal/ttj)] tpcb=[$(read_node /sys/kernel/thermal/target_tpcb)]"
        log_diag "services: frs=$(getprop init.svc.frs) thermald=$(getprop init.svc.thermald) thermal_core=$(getprop init.svc.thermal_core)"
    fi
}

cmd_preset() {
    target="$1"
    opt_log="$2"
    acquire_lock
    load_config
    set_preset_defaults "$target"
    [ -n "$opt_log" ] && LOG_MODE="$opt_log"
    save_config
    release_lock
    cmd_apply 0 1
    echo "OK preset=${PRESET}"
}

cmd_set() {
    acquire_lock
    load_config
    only_log=1
    log_changed=0
    for kv in "$@"; do
        k="${kv%%=*}"
        v="${kv#*=}"
        case "$k" in
            TJ_MAX) TJ_MAX="$v"; PRESET="custom"; only_log=0 ;;
            TPCB_TARGET) TPCB_TARGET="$v"; PRESET="custom"; only_log=0 ;;
            CORE_ISOLATE) CORE_ISOLATE="$v"; PRESET="custom"; only_log=0 ;;
            STOP_FRS) STOP_FRS="$v"; PRESET="custom"; only_log=0 ;;
            ATMC_MODE) ATMC_MODE="$v"; PRESET="custom"; only_log=0 ;;
            CHARGER_GUARD) CHARGER_GUARD="$v"; PRESET="custom"; only_log=0 ;;
            PERF_TUNE) PERF_TUNE="$v"; PRESET="custom"; only_log=0 ;;
            LOG_MODE)
                [ "$v" != "$LOG_MODE" ] && log_changed=1
                LOG_MODE="$v"
                ;;
        esac
    done
    save_config
    release_lock
    if [ "$only_log" -eq 1 ]; then
        if [ "$log_changed" -eq 1 ]; then
            log_info "Log mode set to ${LOG_MODE}"
            if [ "$LOG_MODE" = "diagnostic" ]; then
                log_diag "preset=${PRESET} tj=${TJ_MAX}C pcb=${TPCB_TARGET}C ttj=[$(read_node /sys/kernel/thermal/ttj)]"
                log_diag "services: frs=$(getprop init.svc.frs) thermald=$(getprop init.svc.thermald) thermal_core=$(getprop init.svc.thermal_core)"
            fi
        fi
        echo "OK log_mode=${LOG_MODE}"
        return 0
    fi
    cmd_apply 0 1
    echo "OK preset=${PRESET} tj=${TJ_MAX}C pcb=${TPCB_TARGET}C"
}

cmd_get_logs() {
    if [ -s "$LOGFILE" ]; then
        tail -n 150 "$LOGFILE" 2>/dev/null
    else
        echo "No logs recorded yet."
    fi
}

cmd_clear_logs() {
    mkdir -p /data/local/tmp 2>/dev/null
    : > "$LOGFILE"
    chmod 0644 "$LOGFILE" 2>/dev/null
    : > /dev/.thermanull_log_init
    log_info "Logs cleared"
    echo "OK"
}

cmd_get_config() {
    load_config
    mod_ver="v1.0.0"
    if [ -r "${MODDIR}/module.prop" ]; then
        while IFS='=' read -r mk mv; do
            if [ "$mk" = "version" ]; then
                mv="${mv%"${mv##*[![:space:]]}"}"
                [ -n "$mv" ] && mod_ver="$mv"
                break
            fi
        done < "${MODDIR}/module.prop"
    fi
    printf '{"version":"%s","config":{"preset":"%s","tj_max":%s,"tpcb_target":%s,"core_isolate":"%s","stop_frs":%s,"atmc_mode":"%s","charger_guard":"%s","perf_tune":"%s","log_mode":"%s"}}\n' \
        "$mod_ver" "$PRESET" "$TJ_MAX" "$TPCB_TARGET" "$CORE_ISOLATE" "$STOP_FRS" "$ATMC_MODE" "$CHARGER_GUARD" "$PERF_TUNE" "$LOG_MODE"
}

cmd_status() {
    load_config

    mgr="Unknown"
    if [ -n "$APATCH" ] || [ -d /data/adb/ap ]; then
        mgr="APatch"
    elif [ -n "$KSU" ] || [ -d /data/adb/ksu ]; then
        mgr="KernelSU"
    elif [ -d /data/adb/magisk ]; then
        mgr="Magisk"
    fi

    total_cnt=17
    active_cnt="$(/system/bin/awk '$4 ~ /thermanull/ && $5 ~ /^\/vendor\/etc\/(thermal|advance_thermal_mitigation)\// { seen[$5]=1 } END { c=0; for (k in seen) c++; print c }' /proc/1/mountinfo 2>/dev/null)"
    active_cnt="${active_cnt:-0}"
    if [ "$active_cnt" -lt "$total_cnt" ]; then
        active_cnt=0
        for f in $THERMAL_CONFS; do
            src="${ACTIVE_DIR}/thermal/${f}"
            [ -f "$src" ] || src="${MODDIR}/system/vendor/etc/thermal/${f}"
            cmp -s "$src" "/vendor/etc/thermal/${f}" 2>/dev/null && active_cnt=$((active_cnt + 1))
        done
        for jf in atmc.json atmc_ind.json; do
            src="${ACTIVE_DIR}/advance_thermal_mitigation/${jf}"
            [ -f "$src" ] || src="${MODDIR}/system/vendor/etc/advance_thermal_mitigation/${jf}"
            cmp -s "$src" "/vendor/etc/advance_thermal_mitigation/${jf}" 2>/dev/null && active_cnt=$((active_cnt + 1))
        done
    fi

    hal_vals="$(dumpsys thermalservice 2>/dev/null | /system/bin/awk '
        /Thermal Status:/ { sub(/^.*Thermal Status:[[:space:]]*/, ""); st = $0 + 0; next }
        /Current temperatures from HAL:/ { in_hal = 1; next }
        /Current cooling devices/ { in_hal = 0 }
        in_hal && /mValue=/ {
            val = $0; sub(/^.*mValue=/, "", val); sub(/,.*$/, "", val)
            if ($0 ~ /mName=CPU[,}]/) cpu = sprintf("%.1f", val + 0)
            else if ($0 ~ /mName=GPU[,}]/) gpu = sprintf("%.1f", val + 0)
            else if ($0 ~ /mName=SKIN[,}]/) skin = sprintf("%.1f", val + 0)
            else if ($0 ~ /mName=BATTERY[,}]/) bat = sprintf("%.1f", val + 0)
            else if ($0 ~ /mName=POWER_AMPLIFIER[,}]/) pa = sprintf("%.1f", val + 0)
            else if ($0 ~ /mName=USB_PORT[,}]/) usb = sprintf("%.1f", val + 0)
        }
        END {
            printf "%s|%s|%s|%s|%s|%s|%s\n", st+0, (cpu?cpu:"0.0"), (gpu?gpu:"0.0"), (skin?skin:"0.0"), (bat?bat:"0.0"), (pa?pa:"0.0"), (usb?usb:"0.0")
        }
    ')"
    IFS='|' read -r t_status t_cpu t_gpu t_skin t_bat t_pa t_usb <<EOF
$hal_vals
EOF

    t_apntc=""
    soc_max_mode="unknown"
    bat_mode="unknown"
    usb_mode="unknown"
    for tz in /sys/class/thermal/thermal_zone*; do
        [ -r "$tz/type" ] || continue
        read_node_into zt "$tz/type"
        case "$zt" in
            ap_ntc)
                read_node_into raw "$tz/temp"
                case "$raw" in
                    ''|*[!0-9-]*) ;;
                    *)
                        [ "$raw" -lt 0 ] && raw=0
                        t_apntc="$((raw / 1000)).$(((raw % 1000) / 100))"
                        ;;
                esac
                ;;
            soc_max) read_node_into soc_max_mode "$tz/mode" ;;
            battery) read_node_into bat_mode "$tz/mode" ;;
            usb_board) read_node_into usb_mode "$tz/mode" ;;
        esac
    done

    read_node_into ttj_raw /sys/kernel/thermal/ttj
    read_node_into tpcb_raw /sys/kernel/thermal/target_tpcb
    read_node_into cpu_lim /sys/kernel/thermal/is_cpu_limit
    read_node_into gpu_lim /sys/kernel/thermal/is_gpu_limit
    read_node_into apu_lim /sys/kernel/thermal/is_apu_limit

    read_node_into p0_cur /sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq
    read_node_into p0_max /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq
    read_node_into p4_cur /sys/devices/system/cpu/cpufreq/policy4/scaling_cur_freq
    read_node_into p4_max /sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq
    read_node_into cpus_on /sys/devices/system/cpu/online

    mod_ver="v1.0.0"
    if [ -r "${MODDIR}/module.prop" ]; then
        while IFS='=' read -r mk mv; do
            if [ "$mk" = "version" ]; then
                mv="${mv%"${mv##*[![:space:]]}"}"
                [ -n "$mv" ] && mod_ver="$mv"
                break
            fi
        done < "${MODDIR}/module.prop"
    fi

    cat <<EOF
{
  "version": "$(json_escape "$mod_ver")",
  "manager": "$mgr",
  "device": "$(json_escape "$(getprop ro.product.device)")",
  "model": "$(json_escape "$(getprop ro.product.model)")",
  "android": "$(json_escape "$(getprop ro.build.version.release)")",
  "sdk": "$(json_escape "$(getprop ro.build.version.sdk)")",
  "overlays_active": ${active_cnt},
  "overlays_total": ${total_cnt},
  "config": {
    "preset": "${PRESET}",
    "tj_max": ${TJ_MAX},
    "tpcb_target": ${TPCB_TARGET},
    "core_isolate": "${CORE_ISOLATE}",
    "stop_frs": ${STOP_FRS},
    "atmc_mode": "${ATMC_MODE}",
    "charger_guard": "${CHARGER_GUARD}",
    "perf_tune": "${PERF_TUNE}",
    "log_mode": "${LOG_MODE}"
  },
  "services": {
    "frs": "$(json_escape "$(getprop init.svc.frs)")",
    "thermald": "$(json_escape "$(getprop init.svc.thermald)")",
    "thermal_core": "$(json_escape "$(getprop init.svc.thermal_core)")",
    "thermal_hal": "$(json_escape "$(getprop init.svc.vendor.thermal-mediatek)")"
  },
  "temps": {
    "status": ${t_status:-0},
    "cpu": "${t_cpu:-0.0}",
    "gpu": "${t_gpu:-0.0}",
    "skin": "${t_skin:-0.0}",
    "pcb": "${t_apntc:-${t_skin:-0.0}}",
    "battery": "${t_bat:-0.0}",
    "usb": "${t_usb:-0.0}",
    "pa": "${t_pa:-0.0}"
  },
  "limits": {
    "ttj": "$(json_escape "$ttj_raw")",
    "target_tpcb": "${tpcb_raw:-0}",
    "cpu_limit": "${cpu_lim:-0}",
    "gpu_limit": "${gpu_lim:-0}",
    "apu_limit": "${apu_lim:-0}",
    "p0_cur": "${p0_cur:-0}",
    "p0_max": "${p0_max:-0}",
    "p4_cur": "${p4_cur:-0}",
    "p4_max": "${p4_max:-0}",
    "online": "$(json_escape "${cpus_on:-0-7}")"
  },
  "safeguards": {
    "hw_protection": true,
    "soc_max_mode": "$(json_escape "$soc_max_mode")",
    "battery_mode": "$(json_escape "$bat_mode")",
    "usb_board_mode": "$(json_escape "$usb_mode")"
  }
}
EOF
}

case "$1" in
    boot) cmd_boot ;;
    apply) cmd_apply "${2:-0}" "${3:-0}" ;;
    preset) cmd_preset "$2" "$3" ;;
    set) shift; cmd_set "$@" ;;
    get_config) cmd_get_config ;;
    get_logs) cmd_get_logs ;;
    clear_logs) cmd_clear_logs ;;
    status) cmd_status ;;
    *)
        echo "Usage: $0 {boot|apply|preset <cooler|balanced|max|stock>|set <K=V ...>|get_config|get_logs|clear_logs|status}" >&2
        exit 1
        ;;
esac
exit 0
