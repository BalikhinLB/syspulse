#!/usr/bin/env bash
# SysPulse — сбор данных для плазмоида io.github.balikhinlb.syspulse
# Вывод: строки вида "ключ=значение". Парсит main.qml.
# GPU: NVIDIA — nvidia-smi (~45 мс); AMD/Intel — sysfs /sys/class/drm (~1–3 мс).
# CPU: сырые счётчики /proc/stat (дельту считает main.qml в памяти); RAM: /proc/meminfo.
# Аргументы: --gpu <nvidia|amd|intel> --index <n> --no-procs
# Без --gpu авто: nvidia → amd → intel.

set -u
NV="${GPU_MONITOR_NVIDIA_SMI:-nvidia-smi}"
GPU_VENDOR=""
GPU_INDEX="${GPU_MONITOR_INDEX:-0}"
GATHER_PROCS=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --gpu)    GPU_VENDOR="${2:-}"; shift 2 ;;
        --index)  GPU_INDEX="${2:-}"; shift 2 ;;
        --no-procs) GATHER_PROCS=0; shift ;;
        *)        shift ;;
    esac
done

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

# cat первого существующего файла (sysfs-показатели)
catf() { local f; for f in "$@"; do [[ -r "$f" ]] && { cat "$f" 2>/dev/null; return; }; done; }

# каталог /sys/class/drm/cardN/device по vendor-id (0x1002 amd, 0x8086 intel), N-й из списка
sys_dev() { # $1=vendid $2=index
    local want="$1" idx=0 d
    for d in /sys/class/drm/card*/device; do
        [[ -r "$d/vendor" ]] || continue
        [[ "$(cat "$d/vendor" 2>/dev/null)" == "$want" ]] || continue
        if (( idx == $2 )); then printf '%s' "$d"; return 0; fi
        (( idx++ ))
    done
    return 1
}

# первый hwmon-каталог устройства, у которого есть датчик с нужным префиксом имени
hwmon_with() { # $1=device-dir $2=префикс ("temp"/"power"/"hwmon")
    local h
    for h in "$1"/hwmon/hwmon*; do
        [[ -d "$h" ]] || continue
        case "$2" in
            temp) [[ -e "$h/temp1_input" ]] && { printf '%s' "$h"; return 0; } ;;
            power) [[ -e "$h/power1_input" ]] && { printf '%s' "$h"; return 0; } ;;
            *) printf '%s' "$h"; return 0 ;;
        esac
    done
    return 1
}

# температура по hwmon: сначала junction/edge, потом первый датчик GPU
pick_temp() { # $1=hwmon-каталог
    local t lbl
    for t in "$1"/temp*_input; do
        [[ -e "$t" ]] || continue
        lbl=$(catf "${t%_input}_label")
        [[ "$lbl" == *unction* || "$lbl" == *dge* ]] && { trim "$(cat "$t" 2>/dev/null)"; return; }
    done
    for t in "$1"/temp*_input; do
        [[ -e "$t" ]] || continue
        lbl=$(catf "${t%_input}_label")
        [[ "$lbl" == *mem* ]] && continue
        trim "$(cat "$t" 2>/dev/null)"; return
    done
}

gpu_nvidia() {
    command -v "$NV" >/dev/null 2>&1 || { echo "error=no-nvidia-smi"; return 1; }
    local csv
    csv=$("$NV" -i "$GPU_INDEX" \
          --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw,power.limit,fan.speed,temperature.gpu.tlimit \
          --format=csv,noheader,nounits 2>/dev/null | head -n 1)
    if [[ -z "$csv" || "$csv" == *"not found"* || "$csv" == "No devices"* ]]; then
        echo "error=no-gpu"
        return 1
    fi
    local name util mem_used mem_total temp power plimit fan tlim
    IFS=',' read -r name util mem_used mem_total temp power plimit fan tlim <<< "$csv"
    echo "name=$(trim "$name")"
    echo "util=$(trim "$util")"
    echo "mem_used=$(trim "$mem_used")"
    echo "mem_total=$(trim "$mem_total")"
    echo "temp=$(trim "${temp%%.*}")"
    echo "power=$(trim "$power")"
    echo "plimit=$(trim "$plimit")"
    [[ "$fan" == *N/A* ]] && echo "fan=-1" || echo "fan=$(trim "$fan")"
    # предел троттлинга: свежие драйверы (Blackwell) отдают не абсолют, а запас до него —
    # суммируем с текущей температурой; получаем порог самой карты, а не догадку
    local tv=${temp%%.*} lv=${tlim//[^0-9]/}
    if [[ -n "$lv" ]] && (( lv > 0 && lv < 40 )) && [[ -n "$tv" ]]; then
        echo "tmax=$(( tv + lv ))"
    fi
    return 0
}

gpu_amd() {
    local dev
    dev=$(sys_dev 0x1002 "$GPU_INDEX") || { echo "error=no-amd-gpu"; return 1; }
    local name busy vram_u vram_t
    name=$(catf "$dev/product_name"); [[ -n "$name" ]] || name="AMD GPU $GPU_INDEX"
    echo "name=${name//|/ }"
    busy=$(catf "$dev/gpu_busy_percent")
    [[ -n "$busy" ]] && echo "util=$(trim "$busy")" || echo "util=0"
    vram_u=$(catf "$dev/mem_info_vram_used"); vram_t=$(catf "$dev/mem_info_vram_total")
    [[ -n "$vram_u" && -n "$vram_t" ]] &&
        echo "mem_used=$(( ${vram_u//[^0-9]/} / 1048576 ))" &&
        echo "mem_total=$(( ${vram_t//[^0-9]/} / 1048576 ))"
    local hwmon
    if hwmon=$(hwmon_with "$dev" temp); then
        local t; t=$(pick_temp "$hwmon")
        [[ -n "$t" ]] && echo "temp=$(( ${t//[^0-9-]/} / 1000 ))"
        local mx; mx=$(catf "$hwmon/temp1_max" "$hwmon/temp1_crit")
        [[ -n "$mx" ]] && echo "tmax=$(( ${mx//[^0-9]/} / 1000 ))"
    fi
    if hwmon=$(hwmon_with "$dev" power); then
        local p; p=$(catf "$hwmon/power1_input")
        [[ -n "$p" ]] && echo "power=$(( ${p//[^0-9]/} / 1000000 ))"
        p=$(catf "$hwmon/power1_cap")
        [[ -n "$p" ]] && echo "plimit=$(( ${p//[^0-9]/} / 1000000 ))"
    fi
    if hwmon=$(hwmon_with "$dev" other); then
        local fan; fan=$(catf "$hwmon/pwm1")
        [[ -n "$fan" ]] && echo "fan=$(( ${fan//[^0-9]/} * 100 / 255 ))"
    fi
    return 0
}

gpu_intel() {
    local dev
    dev=$(sys_dev 0x8086 "$GPU_INDEX") || { echo "error=no-intel-gpu"; return 1; }
    echo "name=Intel GPU $GPU_INDEX"
    local busy vram_u vram_t
    busy=$(catf "$dev/gpu_busy_percent")
    if [[ -n "$busy" ]]; then echo "util=$(trim "$busy")"; else echo "error=intel-sysfs-unavailable"; fi
    vram_u=$(catf "$dev/mem_info_vram_used"); vram_t=$(catf "$dev/mem_info_vram_total")
    [[ -n "$vram_u" && -n "$vram_t" ]] &&
        { echo "mem_used=$(( ${vram_u//[^0-9]/} / 1048576 ))"; echo "mem_total=$(( ${vram_t//[^0-9]/} / 1048576 ))"; }
    local hwmon p
    if hwmon=$(hwmon_with "$dev" power); then
        p=$(catf "$hwmon/power1_input")
        [[ -n "$p" ]] && echo "power=$(( ${p//[^0-9]/} / 1000000 ))"
    fi
    return 0
}

gather_gpu() {
    if [[ -z "$GPU_VENDOR" ]]; then
        if command -v "$NV" >/dev/null 2>&1; then gpu_nvidia; return; fi
        if grep -qs 0x1002 /sys/class/drm/card*/device/vendor 2>/dev/null; then gpu_amd; return; fi
        gpu_intel; return
    fi
    case "$GPU_VENDOR" in
        nvidia) gpu_nvidia ;;
        amd)    gpu_amd ;;
        intel)  gpu_intel ;;
        *)      echo "error=bad-vendor"; return 1 ;;
    esac
}

gather_gpu || exit 0

# Топ процессов, держащих видеопамять (только NVIDIA; лимит 8).
if (( GATHER_PROCS )) && [[ "$GPU_VENDOR" == "nvidia" || -z "$GPU_VENDOR" ]] && command -v "$NV" >/dev/null 2>&1; then
"$NV" -i "$GPU_INDEX" --query-compute-apps=pid,process_name,used_memory \
      --format=csv,noheader 2>/dev/null \
| sort -t',' -k3 -rn | head -n 8 \
| while IFS=',' read -r pid pname pmem; do
    pname="${pname##*/}"
    echo "proc=${pid}|${pname//|/ }|$(trim "$pmem")"
done
fi

# Топ процессов по резидентной памяти (для попапа, без привязки к вендору).
if (( GATHER_PROCS )); then
ps -eo rss=,pid=,comm= --sort=-rss 2>/dev/null | head -n 8 \
| while read -r rss pid comm; do
    echo "rproc=${pid}|${comm//|/ }|$(( rss / 1024 ))"
done
fi

# --- CPU: сырые накопительные счётчики (user nice sys idle iowait irq softirq steal);
#     % считается в main.qml как дельта между соседними опросами ---
read -r _ u n s i w q sq st rest < /proc/stat
echo "stat=$u $n $s $i $w $q $sq $st"

# По ядрам: та же дельта, только отдельно для каждого cpuN.
core_line=""
while read -r label cu cn cs ci cw cq csq cst rest; do
    [[ "$label" == cpu* ]] || continue
    n="${label#cpu}"
    [[ "$n" =~ ^[0-9]+$ ]] || continue
    core_line+="${core_line:+;}${n},${cu},${cn},${cs},${ci},${cw},${cq},${csq},${cst}"
done < /proc/stat
echo "cores=$core_line"

# --- RAM: MemTotal − MemAvailable + кэш/буферы и swap, в MiB ---
read -r mt ma ca bu st sf < <(awk \
    '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} /^Cached:/{c=$2} /^Buffers:/{b=$2}
     /^SwapTotal:/{s=$2} /^SwapFree:/{f=$2}
     END{print t+0, a+0, c+0, b+0, s+0, f+0}' /proc/meminfo)
echo "ram_used=$(( (mt - ma) / 1024 ))"
echo "ram_total=$(( mt / 1024 ))"
echo "ram_cached=$(( (ca + bu) / 1024 ))"
echo "swap_used=$(( (st - sf) / 1024 ))"
echo "swap_total=$(( st / 1024 ))"
