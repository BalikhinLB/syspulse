#!/usr/bin/env bash
# SysPulse — список видеокарт для выбора в настройках/попапе.
# Вывод: vendor=<nvidia|amd|intel>|index=<n>|model=<имя>
# NVIDIA — по счётчику nvidia-smi; AMD/Intel — по /sys/class/drm/card*/device/vendor.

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
        local name
        name=$("$nv" -i "$i" --query-gpu=name --format=csv,noheader 2>/dev/null | head -n 1)
        [[ -n "$name" ]] || name="NVIDIA GPU $i"
        echo "vendor=nvidia|index=$i|model=${name//|/ }"
    done
}

sys_probe() {
    local d vendor idx=(0 0 0)   # счётчики индексов: amd, intel
    for d in /sys/class/drm/card[0-9]*/device; do
        [[ -r "$d/vendor" ]] || continue
        vendor=$(cat "$d/vendor" 2>/dev/null)
        local line=""
        case "$vendor" in
            0x1002)
                local idx_now=${idx[0]} name=""
                (( idx[0]++ ))
                if [[ -r "$d/product_name" ]]; then
                    name=$(cat "$d/product_name" 2>/dev/null)
                fi
                [[ -n "$name" ]] || name="AMD GPU $idx_now"
                line="vendor=amd|index=$idx_now|model=${name//|/ }"
                ;;
            0x8086)
                local busy=""
                local idx_now=${idx[1]}
                # older i915 не отдаёт загрузку через sysfs — такую карту показывать бессмысленно
                [[ -r "$d/gpu_busy_percent" ]] || continue
                (( idx[1]++ ))
                line="vendor=intel|index=$idx_now|model=Intel GPU $idx_now"
                ;;
            *) continue ;;
        esac
        echo "$line"
    done
}

nv_probe
sys_probe
