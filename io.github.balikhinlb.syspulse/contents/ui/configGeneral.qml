import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami

// Страница настроек — это KCM, а не QML виджета: объекта `plasmoid` здесь нет,
// значения берутся и сохраняются через свойства cfg_<имя записи из main.xml>.
KCM.SimpleKCM {
    id: root

    property string cfg_gpuVendor
    property int cfg_gpuIndex
    property bool cfg_showMem
    property bool cfg_showTemp
    property bool cfg_showCpu
    property bool cfg_showRam
    property int cfg_pollInterval
    property int cfg_procEveryMs
    property int cfg_tempCeil

    // список карт собираем сами тем же скриптом, что и попап: в списке только те
    // видеокарты, которые действительно отдают данные (никаких «просто NVIDIA/AMD/Intel»)
    property string scanPath: decodeURIComponent(Qt.resolvedUrl("../scripts/gpu-scan.sh"))
        .replace(/^file:\/\/\/?/, "/")
    property var gpuList: []
    property bool scanFailed: false

    function scanGpus() {
        scan.exec("bash '" + root.scanPath + "'", function (result) {
            const out = [];
            for (const line of (result.stdout ?? "").split(/\r?\n/)) {
                if (!line.startsWith("vendor=")) continue;
                const kv = {};
                for (const part of line.split("|")) {
                    const eq = part.indexOf("=");
                    if (eq > 0) kv[part.slice(0, eq)] = part.slice(eq + 1);
                }
                out.push({
                    vendor: kv.vendor,
                    index: Number(kv.index ?? 0),
                    model: kv.model ?? "",
                    tmax: Number(kv.tmax ?? -1)
                });
            }
            root.gpuList = out;
            root.scanFailed = result.exitCode !== 0 || out.length === 0;
            // сохранённый выбор мог остаться от другой системы (например gpuVendor=amd,
            // а AMD здесь нет) — такой режим заведомо пустой, снимаем его
            if (out.length > 0 && root.cfg_gpuVendor !== "auto"
                && !out.some(g => g.vendor === root.cfg_gpuVendor && g.index === root.cfg_gpuIndex)) {
                root.cfg_gpuVendor = "auto";
                root.cfg_gpuIndex = 0;
            }
        });
    }

    Component.onCompleted: scanGpus()

    RunCommand {
        id: scan
    }

    readonly property bool haveList: gpuList.length > 0
    readonly property int currentEntry: {
        if (cfg_gpuVendor === "auto") return -1;
        return gpuList.findIndex(g => g.vendor === cfg_gpuVendor && g.index === cfg_gpuIndex);
    }
    // карта, чей предел реально используется: выбранная или первая в списке (авто)
    readonly property var activeCard: {
        if (!haveList) return null;
        return currentEntry >= 0 ? gpuList[currentEntry] : gpuList[0];
    }
    readonly property int activeTmax: activeCard ? (activeCard.tmax ?? -1) : -1

    ColumnLayout {
        Kirigami.FormLayout {
            Layout.fillWidth: true

            ComboBox {
                id: gpuCombo
                Kirigami.FormData.label: i18n("Видеокарта:")
                Layout.fillWidth: true
                model: {
                    const out = [i18n("Авто (первая доступная)")];
                    for (const g of gpuList)
                        out.push(`${g.model} — ${g.vendor}[${g.index}]`);
                    return out;
                }
                currentIndex: currentEntry >= 0 ? currentEntry + 1 : 0
                onActivated: function (ix) {
                    if (ix <= 0) {
                        root.cfg_gpuVendor = "auto";
                        root.cfg_gpuIndex = 0;
                        return;
                    }
                    const g = gpuList[ix - 1];
                    root.cfg_gpuVendor = g.vendor;
                    root.cfg_gpuIndex = g.index;
                }
            }

            Label {
                visible: root.scanFailed
                Kirigami.FormData.label: i18n("Найдено карт:")
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: Kirigami.Theme.disabledTextColor
                text: i18n("ни одной — виджет показывает только CPU и RAM")
            }

            Label {
                visible: root.activeTmax > 0
                Kirigami.FormData.label: i18n("Предел троттлинга:")
                color: Kirigami.Theme.disabledTextColor
                text: i18n("%1 °C — от него считается температурная шкала").arg(root.activeTmax)
            }

            SpinBox {
                id: pollSpin
                Kirigami.FormData.label: i18n("Интервал опроса (мс):")
                from: 250
                to: 5000
                stepSize: 250
                value: cfg_pollInterval
                onValueModified: cfg_pollInterval = value
            }

            SpinBox {
                id: procSpin
                Kirigami.FormData.label: i18n("Обновлять списки процессов (мс):")
                from: 1000
                to: 30000
                stepSize: 1000
                value: cfg_procEveryMs
                onValueModified: cfg_procEveryMs = value
            }

            SpinBox {
                id: tempCeilSpin
                Kirigami.FormData.label: i18n("Предел температурной шкалы (°C):")
                from: 0
                to: 130
                stepSize: 5
                value: cfg_tempCeil
                // у SpinBox из QtQuick.Controls нет specialValueText — «Авто» рисуем через textFromValue
                textFromValue: function (value, locale) {
                    if (value > 0)
                        return String(value);
                    return i18n("Авто")
                        + (root.activeTmax > 0 ? i18n(" — предел карты %1 °C").arg(root.activeTmax) : "");
                }
                onValueModified: cfg_tempCeil = value
            }

            CheckBox {
                Kirigami.FormData.label: i18n("Показывать:")
                checked: cfg_showMem
                onCheckedChanged: cfg_showMem = checked
                text: i18n("VRAM")
            }
            CheckBox {
                checked: cfg_showTemp
                onCheckedChanged: cfg_showTemp = checked
                text: i18n("Температуру GPU")
            }
            CheckBox {
                checked: cfg_showCpu
                onCheckedChanged: cfg_showCpu = checked
                text: i18n("CPU")
            }
            CheckBox {
                checked: cfg_showRam
                onCheckedChanged: cfg_showRam = checked
                text: i18n("RAM")
            }

            Label {
                Kirigami.FormData.label: i18n("Что измеряется:")
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: Kirigami.Theme.disabledTextColor
                text: i18n("NVIDIA — nvidia-smi (загрузка, VRAM, температура, мощность, кулер, процессы с VRAM); "
                    + "AMD — sysfs (загрузка, VRAM, температура, мощность); "
                    + "Intel — sysfs, только если ядро отдаёт gpu_busy_percent (новые i915/Arc). "
                    + "В списке только карты, которые действительно отдают данные; "
                    + "если в системе несколько карт, переключатель есть и в попапе виджета.")
            }

            Label {
                Kirigami.FormData.label: i18n("Температурная шкала:")
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: Kirigami.Theme.disabledTextColor
                text: i18n("Она привязана к пределу самой карты, а не к «100 градусам»: внизу "
                    + "(пустой зелёный столбик) — предел минус 35 °C, выше предела — красный. "
                    + "До ~55 % шкалы цвет остаётся зелёным, потому что это штатная нагрузка: "
                    + "для карты с пределом 87 °C зелёными будут до ~71 °C, жёлтыми ~79 °C, "
                    + "оранжевыми ~84 °C и красными с 87 °C; для карты с пределом 100 °C те же "
                    + "90 °C останутся жёлто-зелёными.")
            }
        }
    }
}
