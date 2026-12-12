import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    // ---------- настройки (диалог «Настроить виджет…») ----------
    readonly property int pollInterval: plasmoid.configuration.pollInterval ?? 500        // мс
    readonly property int procEveryMs: plasmoid.configuration.procEveryMs ?? 4000         // процессы в попапе — раз в столько мс
    readonly property string gpuVendor: plasmoid.configuration.gpuVendor ?? "auto"        // auto|nvidia|amd|intel
    readonly property int gpuIndex: plasmoid.configuration.gpuIndex ?? 0                  // номер карты у выбранного вендора
    readonly property bool showMem: plasmoid.configuration.showMem ?? true                // показывать ли видеопамять
    readonly property bool showTemp: plasmoid.configuration.showTemp ?? false             // показывать ли температуру
    readonly property bool showCpu: plasmoid.configuration.showCpu ?? true                // показывать ли загрузку CPU
    readonly property bool showRam: plasmoid.configuration.showRam ?? true                // показывать ли обычную RAM
    // шкала температуры: 0 = брать предел у самой карты (драйвер его знает), иначе — вручную
    readonly property int tempCeilCfg: plasmoid.configuration.tempCeil ?? 0
    readonly property int tempSpan: 35                                      // ширина зелёной зоны вниз от предела, °C
    // ---------------------------------------------------------------------------

    property string scriptPath: decodeURIComponent(Qt.resolvedUrl("../scripts/syspulse.sh"))
        .replace(/^file:\/\/\/?/, "/")
    property string scanScriptPath: decodeURIComponent(Qt.resolvedUrl("../scripts/gpu-scan.sh"))
        .replace(/^file:\/\/\/?/, "/")

    // список обнаруженных карт: [{vendor, index, model, tmax}] — только те, что реально отдают данные
    property var gpuList: []
    property bool scanned: false

    property bool paused: false
    property bool busy: false
    property bool haveData: false
    property string errorText: ""

    property string gpuName: "NVIDIA GPU"
    property real util: 0        // %
    property int memUsed: 0      // MiB
    property int memTotal: 0     // MiB
    property int temp: -1        // °C
    property int sensorTmax: -1  // °C — предел троттлинга, который сообщил сенсор
    property var procs: []
    property real cpu: 0         // %
    property int ramUsed: 0      // MiB
    property int ramTotal: 0     // MiB
    property real power: -1      // Вт
    property real plimit: -1     // Вт (мощность лимит, может быть N/A)
    property int fan: -1         // % оборотов, -1 = нет данных
    property int ramCached: 0    // MiB (кэш + буферы)
    property int swapUsed: 0     // MiB
    property int swapTotal: 0    // MiB
    property var rprocs: []      // топ по RAM: [pid, имя, MiB]
    property var corePct: []     // % по ядрам (для попапа)

    function gib(mib) {
        return (mib / 1024).toFixed(mib >= 10240 ? 0 : 1);
    }

    // ---------- фиксированная ширина: цифры не прыгают при смене значений ----------
    // моноширинный шрифт + ведущие пробелы: ширина блока постоянна
    readonly property font monoFont: Qt.font({
        family: "monospace",
        pointSize: Kirigami.Theme.defaultFont.pointSize,
        weight: Kirigami.Theme.defaultFont.weight
    })

    function padLeft(s, w) {
        s = String(s);
        while (s.length < w) s = " " + s;
        return s;
    }

    // "  0%" … "100%" — всегда 4 символа
    function pctText(v) {
        if (!root.haveData)
            return root.errorText.length ? root.errorText : "…";
        return padLeft(v.toFixed(0), 3) + "%";
    }
    function utilText() { return pctText(root.util); }
    function cpuText()  { return pctText(root.cpu); }

    // одинаковое число знаков у обоих чисел: от 10 GiB — без дробей
    function memDecimals(total) {
        return total >= 10240 ? 0 : 1;
    }

    // " 0/24G" … "24/24G" — всегда одинаковой длины
    function fmtMem(used, total) {
        if (!root.haveData || total <= 0) return "";
        const d = memDecimals(total);
        const t = (total / 1024).toFixed(d);
        return padLeft((used / 1024).toFixed(d), t.length) + "/" + t + "G";
    }
    function memText() { return fmtMem(root.memUsed, root.memTotal); }
    function ramText() { return fmtMem(root.ramUsed, root.ramTotal); }

    // " 74°" — всегда 4 символа; "—" если датчика нет (AMD/Intel без hwmon-температуры)
    function tempText() {
        if (!root.haveData) return "…";
        return root.temp >= 0 ? padLeft(root.temp, 3) + "°" : padLeft("—", 3) + "°";
    }
    // Температура GPU — отдельная шкала, привязанная к пределу самой карты:
    // у видеокарты 40 °C это простой, но «нормальный» верх разный у разных карт:
    // ноутбучная RTX 5090 уходит в троттлинг около 87 °C, десктопная AMD — около 100–110 °C.
    // therefore низ шкалы (пустой, зелёный) = предел − tempSpan, верх (красный) = предел.
    function tempCeilNow() {
        if (root.tempCeilCfg > 0) return root.tempCeilCfg;
        // 1) предел из скана для той карты, с которой реально работаем
        //    (авто-режим берёт первую карту списка — её же выбирает скрипт)
        const v = root.effVendor();
        let key = null;
        if (v !== "auto") key = `${v}[${root.gpuIndex}]`;
        else if (root.gpuList.length) key = `${root.gpuList[0].vendor}[${root.gpuList[0].index}]`;
        const known = key ? root.gpuLimits[key] : undefined;
        if (known > 0) return known;
        // 2) предел, который сенсор сообщил по ходу опроса  3) нейтральная граница
        return root.sensorTmax > 0 ? root.sensorTmax : 95;
    }
    function tempFrac() {
        if (root.temp < 0) return 0;
        const lo = root.tempCeilNow() - root.tempSpan;
        return Math.min(1, Math.max(0, (root.temp - lo) / root.tempSpan));
    }
    // опорные точки цвета по позиции на шкале (0..1): до ~55 % всё ещё зелёный —
    // это штатная нагрузка, тревога начинается ближе к пределу
    readonly property var tempStops: [
        [0.00, 120], [0.55, 110], [0.75, 70], [0.90, 35], [1.00, 0]
    ]
    function tempColor() {
        if (root.temp < 0) return Kirigami.Theme.neutralTextColor;
        const f = tempFrac();
        const s = root.tempStops;
        let hue = s[0][1];
        for (let i = 1; i < s.length; i++) {
            if (f <= s[i][0]) {
                const f0 = s[i - 1][0], h0 = s[i - 1][1];
                const f1 = s[i][0], h1 = s[i][1];
                hue = h0 + (h1 - h0) * (f - f0) / (f1 - f0);
                break;
            }
            hue = s[i][1];
        }
        return Qt.hsla(Math.max(0, Math.min(120, hue)) / 360, 0.85, 0.55, 1.0);
    }

    function pctOf(used, total) {
        return total > 0 ? used * 100.0 / total : 0;
    }

    function accent() {
        // цвет по загрузке GPU: зелёный → красный
        return loadColor(root.util);
    }

    function memPct() {
        return pctOf(root.memUsed, root.memTotal);
    }

    function ramPct() {
        return pctOf(root.ramUsed, root.ramTotal);
    }

    function memAccent() {
        // цвет по заполненности видеопамяти
        return loadColor(memPct());
    }

    function loadColor(pct) {
        const hue = Math.max(0, Math.min(120, 120 - 120 * pct / 100));
        return Qt.hsla(hue / 360, 0.8, 0.55, 1.0);
    }

    // CPU % за интервал между опросами: сырые счётчики храним в памяти, без диска.
    // Кривые /proc/stat: user nice sys idle iowait irq softirq steal
    function numOr(val, dflt) {
        const n = Number(val);
        return Number.isNaN(n) ? dflt : n;
    }

    // дельта массивов счётчиков в %; idle+iowait — индексы 3 и 4
    function deltaPct(cur, prev) {
        let tot = 0;
        for (let k = 0; k < cur.length; k++) tot += cur[k] - prev[k];
        const idle = (cur[3] + cur[4]) - (prev[3] + prev[4]);
        if (tot <= 0) return -1;
        return Math.max(0, Math.min(100, (100 * (tot - idle)) / tot));
    }

    property string prevStat: ""
    function applyCpuDelta(val) {
        const cur = val.split(" ").map(Number);
        if (root.prevStat) {
            const d = deltaPct(cur, root.prevStat.split(" ").map(Number));
            if (d >= 0) root.cpu = d;
        }
        root.prevStat = val;
    }

    // то же по каждому ядру: "idx,user,nice,sys,idle,iowait,irq,softirq,steal;…"
    property string prevCores: ""
    function applyCoreDelta(val) {
        const cur = val.split(";");
        if (root.prevCores) {
            const prev = root.prevCores.split(";");
            const out = [];
            for (let g = 0; g < cur.length && g < prev.length; g++) {
                const d = deltaPct(cur[g].split(",").slice(1).map(Number),
                                   prev[g].split(",").slice(1).map(Number));
                out.push(d >= 0 ? d : (root.corePct[g] ?? 0));
            }
            root.corePct = out;
        }
        root.prevCores = val;
    }

    function parseOutput(out, withProcs) {
        const lines = out.split(/\r?\n/);
        const procs = [];
        const rprocs = [];
        let parsed = false;
        for (const line of lines) {
            const eq = line.indexOf("=");
            if (eq < 0) continue;
            const key = line.slice(0, eq).trim();
            const val = line.slice(eq + 1).trim();
            switch (key) {
                case "error":  root.errorText = val; parsed = true; break;
                case "name":   root.gpuName = val; parsed = true; break;
                case "util":   root.util = Number(val); parsed = true; break;
                case "mem_used":  root.memUsed = Number(val); parsed = true; break;
                case "mem_total": root.memTotal = Number(val); parsed = true; break;
                case "temp":   root.temp = Number(val); parsed = true; break;
                case "tmax":   root.sensorTmax = numOr(val, -1); parsed = true; break;
                case "power":  root.power = numOr(val, -1); parsed = true; break;
                case "plimit": root.plimit = numOr(val, -1); parsed = true; break;
                case "fan":    root.fan = numOr(val, -1); parsed = true; break;
                case "stat":   root.applyCpuDelta(val); parsed = true; break;
                case "cores":  root.applyCoreDelta(val); parsed = true; break;
                case "ram_used":  root.ramUsed = Number(val); parsed = true; break;
                case "ram_total": root.ramTotal = Number(val); parsed = true; break;
                case "ram_cached": root.ramCached = Number(val); parsed = true; break;
                case "swap_used":  root.swapUsed = Number(val); parsed = true; break;
                case "swap_total": root.swapTotal = Number(val); parsed = true; break;
                case "proc":   procs.push(val.split("|")); parsed = true; break;
                case "rproc":  rprocs.push(val.split("|")); parsed = true; break;
            }
        }
        if (withProcs) {
            root.procs = procs;
            root.rprocs = rprocs;
        }
        return parsed;
    }

    function fallbackCommand() {
        return "nvidia-smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu "
            + "--format=csv,noheader,nounits";
    }

    function handleFallback(result) {
        const parts = (result.stdout ?? "").trim().split(",");
        if (parts.length >= 4) {
            root.gpuName = parts[0].trim();
            root.util = Number(parts[1]);
            root.memUsed = Number(parts[2]);
            root.memTotal = Number(parts[3]);
            root.temp = parts.length > 4 ? Number(parts[4]) : -1;
            root.haveData = true;
            root.errorText = "";
        } else {
            root.errorText = "nvidia-smi недоступен";
        }
    }

    function errorTextFor(code) {
        switch (code) {
            case "no-nvidia-smi": return "нет nvidia-smi";
            case "no-amd-gpu":    return "AMD GPU не найдена";
            case "no-intel-gpu":  return "Intel GPU не найдена";
            case "no-gpu":        return "GPU не найден";
            case "intel-sysfs-unavailable": return "Intel: нет sysfs-счётчика";
            default: return "нет данных GPU";
        }
    }

    // аргументы сенсора: заодно замечаем смену настроек (диалог/переключатель в попапе)
    property string sensorArgs: ""
    // вендор, с которым реально работаем. Настройка могла остаться от другой карты
    // или другой системы (например gpuVendor=amd, а AMD в системе нет) — такой режим
    // заведомо пустой, поэтому возвращаемся на авто
    function effVendor() {
        const v = root.gpuVendor;
        if (v === "auto" || !root.scanned) return v;
        return root.gpuList.some(g => g.vendor === v && g.index === root.gpuIndex) ? v : "auto";
    }

    function currentArgs() {
        let a = [];
        const v = root.effVendor();
        if (v !== "auto")
            a = a.concat(["--gpu", v, "--index", String(root.gpuIndex)]);
        return a;
    }

    property int lastProcAt: 0

    function sample() {
        if (root.paused || root.busy) return;
        root.busy = true;
        const args = currentArgs();
        if (args.join(" ") !== root.sensorArgs) {
            root.sensorArgs = args.join(" ");
            root.prevStat = ""; root.prevCores = "";   // новый источник — прошлые счётчики невалидны
            root.sensorTmax = -1;                      // и предел у другой карты другой
        }
        // процессы нужны только в тултипе — просим их раз в procEveryMs
        const full = Date.now() - root.lastProcAt >= root.procEveryMs;
        if (full) root.lastProcAt = Date.now();
        const cmd = "bash '" + root.scriptPath + "' " + args.join(" ") + (full ? "" : " --no-procs");
        runner.exec(cmd, function (result) {
            const ok = (result.exitCode === 0) && parseOutput(result.stdout ?? "", full);
            if (!ok || root.errorText !== "") {
                const code = root.errorText;
                // если GPU не нашёлся и он не выбран вручную — пробуем nvidia-smi напрямую
                const v = effVendor();
                if (v === "auto" || v === "nvidia") {
                    runner.exec(fallbackCommand(), function (r2) {
                        handleFallback(r2);
                        if (!root.haveData && code) root.errorText = errorTextFor(code);
                        root.busy = false;
                    });
                } else {
                    root.haveData = false;
                    root.errorText = errorTextFor(code);
                    root.busy = false;
                }
            } else {
                root.haveData = true;
                root.errorText = "";
                root.busy = false;
            }
        });
    }

    // ---------- подсказка ----------
    property string tooltipHtml: {
        if (!haveData) {
            return errorText.length ? errorText : "Собираю данные…";
        }
        let html = `GPU: <b>${util.toFixed(0)}%</b>, VRAM: <b>${gib(memUsed)} / ${gib(memTotal)} GiB</b><br>`;
        if (temp >= 0) {
            html += `Температура GPU: <b>${temp} °C</b> (предел карты ${tempCeilNow()} °C)<br>`;
        }
        html += `CPU: <b>${cpu.toFixed(0)}%</b>, RAM: <b>${gib(ramUsed)} / ${gib(ramTotal)} GiB</b><br>`;
        if (procs.length) {
            html += "<br>Процессы (видеопамять):<br>";
            for (const p of procs) {
                html += `${p[1]} — ${p[2]}<br>`;
            }
        }
        html += "<br><i>клик — подробные графики</i>";
        return html;
    }

    toolTipMainText: haveData ? gpuName : "SysPulse"
    toolTipSubText: tooltipHtml
    toolTipTextFormat: Text.RichText

    // ---------- опрос ----------
    Timer {
        interval: root.pollInterval
        repeat: true
        triggeredOnStart: true
        running: !root.paused
        onTriggered: root.sample()
    }

    // один раз при старте: какие видеокарты вообще есть в системе
    // предел троттлинга по данным скана: "vendor[index]" → °C
    property var gpuLimits: ({})

    function scanGpus() {
        runner.exec("bash '" + root.scanScriptPath + "'", function (result) {
            const out = [];
            const lim = {};
            for (const line of (result.stdout ?? "").split(/\r?\n/)) {
                if (!line.startsWith("vendor=")) continue;
                const kv = {};
                for (const part of line.split("|")) {
                    const eq = part.indexOf("=");
                    if (eq > 0) kv[part.slice(0, eq)] = part.slice(eq + 1);
                }
                const g = {
                    vendor: kv.vendor, index: Number(kv.index ?? 0),
                    model: kv.model ?? "", tmax: Number(kv.tmax ?? -1)
                };
                out.push(g);
                if (g.tmax > 0) lim[`${g.vendor}[${g.index}]`] = g.tmax;
            }
            root.gpuList = out;
            root.gpuLimits = lim;
            root.scanned = true;
        });
    }

    Component.onCompleted: root.scanGpus()

    RunCommand {
        id: runner
    }

    // ---------- виджет на панель (компакт-репрезентация) ----------
    implicitWidth: compact.implicitWidth
    implicitHeight: compact.implicitHeight

    Layout.minimumWidth: compact.implicitWidth
    Layout.preferredWidth: compact.implicitWidth
    Layout.maximumWidth: compact.implicitWidth
    Layout.minimumHeight: compact.implicitHeight
    Layout.preferredHeight: compact.implicitHeight
    Layout.maximumHeight: compact.implicitHeight

    compactRepresentation: Item {
        id: compact
        implicitWidth: row.implicitWidth
        implicitHeight: row.implicitHeight

        // В Plasma 6 панель берёт ограничения размера с самой компакт-репрезентации:
        // фиксируем их по implicit, иначе виджет растягивается и перекрывает соседей.
        Layout.minimumWidth: implicitWidth
        Layout.preferredWidth: implicitWidth
        Layout.maximumWidth: implicitWidth
        Layout.minimumHeight: implicitHeight
        Layout.preferredHeight: implicitHeight
        Layout.maximumHeight: implicitHeight

        RowLayout {
            id: row
            anchors.fill: parent
            spacing: Kirigami.Units.smallSpacing

            Text {
                text: "GPU"
                color: "white"
                font: Kirigami.Theme.defaultFont
            }

            Gauge {
                fraction: root.util / 100
                fillColor: root.haveData ? root.accent() : Kirigami.Theme.neutralTextColor
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: compactText.height
            }

            Text {
                id: compactText
                text: root.utilText()
                color: "white"
                font: root.monoFont
            }

            // температура этой же GPU — сразу после загрузки
            Text {
                visible: root.showTemp
                text: "T"
                color: "white"
                font: Kirigami.Theme.defaultFont
                Layout.leftMargin: Kirigami.Units.smallSpacing
            }

            Gauge {
                visible: root.showTemp
                fraction: root.tempFrac()
                fillColor: root.tempColor()
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: compactText.height
            }

            Text {
                visible: root.showTemp
                text: root.tempText()
                color: "white"
                font: root.monoFont
            }

            Text {
                visible: root.showMem
                text: "VRAM"
                color: "white"
                font: Kirigami.Theme.defaultFont
                Layout.leftMargin: Kirigami.Units.smallSpacing
            }

            Gauge {
                visible: root.showMem
                fraction: root.memPct() / 100
                fillColor: root.haveData ? root.memAccent() : Kirigami.Theme.neutralTextColor
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: compactText.height
            }

            Text {
                visible: root.showMem
                text: root.memText()
                color: "white"
                font: root.monoFont
            }

            Text {
                visible: root.showCpu
                text: "CPU"
                color: "white"
                font: Kirigami.Theme.defaultFont
                Layout.leftMargin: Kirigami.Units.smallSpacing
            }

            Gauge {
                visible: root.showCpu
                fraction: root.cpu / 100
                fillColor: root.haveData ? loadColor(root.cpu) : Kirigami.Theme.neutralTextColor
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: compactText.height
            }

            Text {
                visible: root.showCpu
                text: root.cpuText()
                color: "white"
                font: root.monoFont
            }

            Text {
                visible: root.showRam
                text: "RAM"
                color: "white"
                font: Kirigami.Theme.defaultFont
                Layout.leftMargin: Kirigami.Units.smallSpacing
            }

            Gauge {
                visible: root.showRam
                fraction: root.ramPct() / 100
                fillColor: root.haveData ? loadColor(root.ramPct()) : Kirigami.Theme.neutralTextColor
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: compactText.height
            }

            Text {
                visible: root.showRam
                text: root.ramText()
                color: "white"
                font: root.monoFont
            }
        }

        // клик по виджету открывает/закрывает попап с подробностями
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            cursorShape: Qt.PointingHandCursor
            onClicked: root.expanded = !root.expanded
        }
    }

    // ---------- попап по клику ----------
    fullRepresentation: ColumnLayout {
        implicitWidth: 400
        spacing: Kirigami.Units.smallSpacing

        RowLayout {
            Layout.fillWidth: true
            Text {
                text: root.gpuName
                font.bold: true
                color: Kirigami.Theme.textColor
            }
            Item { Layout.fillWidth: true }
            // переключатель карты — только если в системе больше одной GPU
            ComboBox {
                id: gpuSwitch
                visible: root.gpuList.length > 1
                Layout.preferredWidth: Math.min(implicitContentWidth + 40, 240)
                model: ["Авто (первая доступная)"]
                    .concat(root.gpuList.map(g => `${g.model} [${g.vendor}${g.index}]`))
                currentIndex: {
                    root.gpuList;   // пересчитать, когда список карт определился
                    const v = root.effVendor();
                    if (v === "auto") return 0;
                    return root.gpuList.findIndex(g => g.vendor === v && g.index === root.gpuIndex) + 1;
                }
                onActivated: function (ix) {
                    if (ix <= 0) {
                        plasmoid.configuration.gpuVendor = "auto";
                        plasmoid.configuration.gpuIndex = 0;
                        return;
                    }
                    const g = root.gpuList[ix - 1];
                    if (!g) return;
                    plasmoid.configuration.gpuVendor = g.vendor;
                    plasmoid.configuration.gpuIndex = g.index;
                }
            }
        }

        StatBar { label: "GPU";   fraction: root.util / 100; valueText: root.util.toFixed(0) + "%"; barColor: root.accent() }
        StatBar { label: "VRAM";  fraction: root.memPct() / 100; valueText: `${gib(memUsed)} / ${gib(memTotal)} GiB`; barColor: root.memAccent() }
        StatBar { label: "Темп."; fraction: root.tempFrac();
                  valueText: root.temp >= 0 ? `${root.temp} / ${root.tempCeilNow()} °C` : "н/д";
                  barColor: root.tempColor() }
        StatBar { label: "Мощн."; fraction: root.plimit > 0 && root.power >= 0 ? Math.min(1, root.power / root.plimit) : 0;
                  valueText: root.power >= 0 ? (root.plimit > 0 ? `${root.power.toFixed(0)} / ${root.plimit.toFixed(0)} Вт` : `${root.power.toFixed(0)} Вт`) : "н/д";
                  barColor: Kirigami.Theme.highlightColor }
        StatBar { label: "Кулер"; fraction: root.fan >= 0 ? root.fan / 100 : 0;
                  valueText: root.fan >= 0 ? `${root.fan} %` : "н/д"; barColor: Kirigami.Theme.highlightColor }

        Rectangle { Layout.fillWidth: true; height: 1; opacity: 0.4; color: Kirigami.Theme.disabledTextColor }

        Text { text: "CPU"; font.bold: true; color: Kirigami.Theme.textColor }
        StatBar { label: "загрузка"; fraction: root.cpu / 100; valueText: root.cpu.toFixed(0) + "%"; barColor: loadColor(root.cpu) }

        Text {
            visible: root.corePct.length > 0
            text: `по ядрам (${root.corePct.length})`
            color: Kirigami.Theme.disabledTextColor
            font.pointSize: Math.max(6, Kirigami.Theme.defaultFont.pointSize - 2)
        }
        Flow {
            visible: root.corePct.length > 0
            Layout.fillWidth: true
            spacing: 3
            Repeater {
                model: root.corePct
                Item {
                    width: 13; height: 30
                    Text {
                        text: index
                        color: Kirigami.Theme.disabledTextColor
                        font.pointSize: Math.max(6, Kirigami.Theme.defaultFont.pointSize - 3)
                    }
                    Rectangle {
                        id: coreBar
                        anchors.bottom: parent.bottom
                        width: 13; height: 17; radius: 2
                        color: Qt.alpha(Kirigami.Theme.disabledTextColor, 0.25)
                        Rectangle {
                            anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
                            radius: parent.radius
                            height: parent.height * Math.max(0, Math.min(1, modelData / 100))
                            color: root.loadColor(modelData)
                        }
                    }
                }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; opacity: 0.4; color: Kirigami.Theme.disabledTextColor }

        Text { text: "RAM"; font.bold: true; color: Kirigami.Theme.textColor }
        StatBar { label: "RAM";  fraction: root.ramPct() / 100; valueText: `${gib(ramUsed)} / ${gib(ramTotal)} GiB`; barColor: loadColor(ramPct()) }
        StatBar { label: "кэш";  fraction: root.ramTotal > 0 ? Math.min(1, root.ramCached / root.ramTotal) : 0; valueText: `${gib(root.ramCached)} GiB`; barColor: Kirigami.Theme.highlightColor }
        StatBar { visible: root.swapTotal > 0; label: "swap";
                  fraction: pctOf(root.swapUsed, root.swapTotal) / 100;
                  valueText: `${gib(root.swapUsed)} / ${gib(root.swapTotal)} GiB`;
                  barColor: loadColor(pctOf(root.swapUsed, root.swapTotal)) }

        Rectangle { Layout.fillWidth: true; height: 1; opacity: 0.4; color: Kirigami.Theme.disabledTextColor }

        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text { text: "ТОП видеопамять"; font.bold: true; color: Kirigami.Theme.disabledTextColor }
                Repeater {
                    model: root.procs
                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: `${modelData[1]} — ${modelData[2]}`
                        color: Kirigami.Theme.textColor
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text { text: "ТОП RAM"; font.bold: true; color: Kirigami.Theme.disabledTextColor }
                Repeater {
                    model: root.rprocs
                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: `${modelData[1]} — ${gib(Number(modelData[2]))} GiB`
                        color: Kirigami.Theme.textColor
                    }
                }
            }
        }

        RowLayout {
            Layout.topMargin: Kirigami.Units.smallSpacing
            Button {
                text: root.paused ? "Продолжить" : "Пауза"
                onClicked: root.paused = !root.paused
            }
            Item { Layout.fillWidth: true }
            Text {
                text: root.paused ? "опрос приостановлен" : `обновление каждые ${root.pollInterval} мс`
                color: Kirigami.Theme.disabledTextColor
            }
        }
    }
}
