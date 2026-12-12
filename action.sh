#!/system/bin/sh

MODDIR="${0%/*}"
CTL="${MODDIR}/bin/thermanull_ctl.sh"

echo "Thermanull Status"
echo "-----------------"

if [ -x "$CTL" ] || [ -f "$CTL" ]; then
    /system/bin/sh "$CTL" status | /system/bin/awk -F'"' '
    /"preset":/         { p = $4 }
    /"tj_max":/         { gsub(/[^0-9]/, "", $3); tj = $3 }
    /"tpcb_target":/    { gsub(/[^0-9]/, "", $3); pcb = $3 }
    /"overlays_active":/{ gsub(/[^0-9]/, "", $3); oa = $3 }
    /"overlays_total":/ { gsub(/[^0-9]/, "", $3); ot = $3 }
    /"cpu":/            { cpu = $4 }
    /"gpu":/            { gpu = $4 }
    /"battery":/        { bat = $4 }
    /"thermal_core":/   { tc = $4 }
    /"frs":/            { frs = $4 }
    END {
        printf "Profile  : %s (%sC SoC / %sC PCB)\n", p, tj, pcb
        printf "Overlays : %s/%s active\n", oa, ot
        printf "Temps    : CPU %sC | GPU %sC | BAT %sC\n", cpu, gpu, bat
        printf "Daemons  : thermal_core=%s | frs=%s\n", tc, frs
    }'
fi

# Launch companion WebUI host app when triggered from Magisk Action
if command -v pm >/dev/null 2>&1 && command -v am >/dev/null 2>&1; then
    for pkg in io.github.a13e300.ksuwebui com.dergoogler.mmrl.wx com.dergoogler.mmrl; do
        if pm path "$pkg" >/dev/null 2>&1; then
            am start -n "${pkg}/.ui.activity.WebUIActivity" --es id "thermanull" >/dev/null 2>&1 || \
            am start -a android.intent.action.MAIN -p "$pkg" >/dev/null 2>&1
            break
        fi
    done
fi

exit 0
