#!/usr/bin/env bash
# SysPulse — список видеокарт для выбора в настройках/попапе.
# Вывод: vendor=<nvidia|amd|intel>|index=<n>|model=<имя>[|tmax=<°C порога троттлинга>]
# Только реально работающие карты: без счётчиков загрузки карта в список не попадает.
# NVIDIA — по nvidia-smi; AMD/Intel — по /sys/class/drm/card*/device/vendor.

set -u

nv_probe() {
    local nv="${GPU_MONITOR_NVIDIA_SMI:-nvidia-smi}"
    command -v "$nv" >/dev/null 2>&1 || return 0
    local n
    n=$("$nv" --query-gpu=count --format=csv,noheader 2>/dev/null | head -n 1)
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    (( n > 8 )) && n=8
    local i
    for ((i = 0; i < n; i++)); do
        local name q tmax=""
        name=$("$nv" -i "$i" --query-gpu=name --format=csv,noheader 2>/dev/null | head -n 1)
        [[ -n "$name" && "$name" != "No devices"* ]] || continue
        # порог, от которого считается температурная шкала:
        # старые драйверы пишут абсолютный "GPU Slowdown Temp", свежие (Blackwell) —
        # только запас до него; у них стабильная константа — "GPU Target Temperature Specification"
        q=$("$nv" -i "$i" -q -d TEMPERATURE 2>/dev/null)
        tmax=$(sed -n 's/.*GPU Slowdown Temp  *: *\([0-9]\{2,3\}\) *C.*/\1/p' <<<"$q" | head -n 1)
        [[ -n "$tmax" ]] || tmax=$(sed -n 's/.*GPU Target Temperature Specification *: *\([0-9]\{2,3\}\) *C.*/\1/p' <<<"$q" | head -n 1)
        if [[ -z "$tmax" ]]; then
            # крайний вариант: текущая температура + запас до T.Limit
            local tm cur lim
            tm=$("$nv" -i "$i" --query-gpu=temperature.gpu,temperature.gpu.tlimit \
                 --format=csv,noheader,nounits 2>/dev/null | head -n 1)
            if [[ "$tm" == *,* ]]; then
                cur=${tm%%,*}; lim=${tm##*,}; lim="${lim//[^0-9]/}"
                [[ -n "$lim" && "$cur" =~ ^[0-9]+([.,][0-9]+)?$ ]] &&
                    (( lim > 0 && lim < 40 )) &&
                    tmax=$(awk -v a="${cur/,/.}" -v b="$lim" 'BEGIN{printf "%d", a+b+0.5}')
            fi
        fi
        [[ "$tmax" =~ ^[0-9]+$ ]] && (( tmax >= 40 && tmax <= 125 )) || tmax=""
        echo "vendor=nvidia|index=$i|model=${name//|/ }${tmax:+|tmax=$tmax}"
    done
}

sys_tmax() { # $1=device-dir
    local h v
    for h in "$1"/hwmon/hwmon*; do
        [[ -d "$h" ]] || continue
        v=$(cat "$h/temp1_max" 2>/dev/null) || continue
        [[ -n "$v" ]] || continue
        v="${v//[^0-9]/}"; [[ -n "$v" ]] && { printf '%s' $(( v / 1000 )); return; }
    done
}

sys_probe() {
    local d vendor idx=(0 0)   # счётчики индексов: amd, intel
    # глоб и порядок нумерации должны совпадать с sys_dev() в syspulse.sh: индекс —
    # это порядковый номер карты данного вендора, «бесполезные» карты тоже считаются,
    # иначе выбор в списке указал бы на другую карту
    for d in /sys/class/drm/card*/device; do
        [[ -r "$d/vendor" ]] || continue
        vendor=$(cat "$d/vendor" 2>/dev/null)
        local line=""
        case "$vendor" in
            0x1002)
                local idx_now=${idx[0]} name=""
                (( idx[0]++ ))
                # без счётчиков загрузки/VRAM карта бесполезна — не предлагаем её
                [[ -r "$d/gpu_busy_percent" || -r "$d/mem_info_vram_total" ]] || continue
                [[ -r "$d/product_name" ]] && name=$(cat "$d/product_name" 2>/dev/null)
                [[ -n "$name" ]] || name="AMD GPU $idx_now"
                local tmax; tmax=$(sys_tmax "$d")
                line="vendor=amd|index=$idx_now|model=${name//|/ }${tmax:+|tmax=$tmax}"
                ;;
            0x8086)
                local idx_now=${idx[1]}
                (( idx[1]++ ))
                # старый i915 не отдаёт загрузку через sysfs — такую карту не показываем
                [[ -r "$d/gpu_busy_percent" ]] || continue
                local tmax; tmax=$(sys_tmax "$d")
                line="vendor=intel|index=$idx_now|model=Intel GPU $idx_now${tmax:+|tmax=$tmax}"
                ;;
            *) continue ;;
        esac
        echo "$line"
    done
}

nv_probe
sys_probe
