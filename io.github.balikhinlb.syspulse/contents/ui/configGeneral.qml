import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

KCM.SimpleKCM {
    id: root

    // список карт присылает main.qml (скрипт gpu-scan.sh) через proxyInterface;
    // если он не пришёл — режимы venдор/индекс выбираются вручную
    readonly property var gpuList: Plasmoid.proxyInterface ? Plasmoid.proxyInterface.gpuList : []

    property string cfg_gpuVendor
    property int cfg_gpuIndex
    property bool cfg_showMem
    property bool cfg_showTemp
    property bool cfg_showCpu
    property bool cfg_showRam

    readonly property bool haveList: Array.isArray(gpuList) && gpuList.length > 0

    // температурный предел активной карты — его сообщает драйвер через сенсор
    readonly property int cardLimit: Plasmoid.proxyInterface ? (Plasmoid.proxyInterface.tempLimit ?? -1) : -1

    ColumnLayout {
        Kirigami.FormLayout {
            Layout.fillWidth: true

            ComboBox {
                id: gpuCombo
                Kirigami.FormData.label: i18n("Видеокарта:")
                Layout.fillWidth: true
                model: {
                    if (root.haveList) {
                        const out = [i18n("Авто (первая доступная)")];
                        for (const g of gpuList)
                            out.push(`${g.model} — ${g.vendor}[${g.index}]`);
                        return out;
                    }
                    return [i18n("Авто (первая доступная)"), "NVIDIA", "AMD", "Intel"];
                }
                currentIndex: {
                    if (root.cfg_gpuVendor === "auto") return 0;
                    if (root.haveList) {
                        const ix = gpuList.findIndex(
                            g => g.vendor === root.cfg_gpuVendor && g.index === root.cfg_gpuIndex);
                        return ix >= 0 ? ix + 1 : 0;
                    }
                    return ["", "nvidia", "amd", "intel"].indexOf(root.cfg_gpuVendor);
                }
                onActivated: function (ix) {
                    if (ix <= 0) {
                        root.cfg_gpuVendor = "auto";
                        root.cfg_gpuIndex = 0;
                        return;
                    }
                    if (root.haveList) {
                        const g = gpuList[ix - 1];
                        root.cfg_gpuVendor = g.vendor;
                        root.cfg_gpuIndex = g.index;
                    } else {
                        root.cfg_gpuVendor = ["", "nvidia", "amd", "intel"][ix];
                    }
                }
            }

            SpinBox {
                id: gpuIndexSpin
                Kirigami.FormData.label: i18n("Номер карты у вендора:")
                from: 0
                to: 7
                value: root.cfg_gpuIndex
                onValueModified: root.cfg_gpuIndex = value
            }

            SpinBox {
                id: pollSpin
                Kirigami.FormData.label: i18n("Интервал опроса (мс):")
                from: 250
                to: 5000
                stepSize: 250
                value: plasmoid.configuration.pollInterval ?? 500
                onValueModified: plasmoid.configuration.pollInterval = value
            }

            SpinBox {
                id: procSpin
                Kirigami.FormData.label: i18n("Обновлять списки процессов (мс):")
                from: 1000
                to: 30000
                stepSize: 1000
                value: plasmoid.configuration.procEveryMs ?? 4000
                onValueModified: plasmoid.configuration.procEveryMs = value
            }

            SpinBox {
                id: tempCeilSpin
                Kirigami.FormData.label: i18n("Предел температурной шкалы (°C):")
                from: 0
                to: 130
                stepSize: 5
                value: plasmoid.configuration.tempCeil ?? 0
                specialValueText: i18n("Авто") + (root.cardLimit > 0 ? i18n(" — предел карты %1 °C").arg(root.cardLimit) : "")
                onValueModified: plasmoid.configuration.tempCeil = value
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
                Kirigami.FormData.label: i18n("Как это работает:")
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: Kirigami.Theme.disabledTextColor
                text: i18n("Температурная шкала привязана к пределу самой карты, а не к «100 градусам»: "
                    + "внизу (пустой зелёный столбик) — предел минус 35 °C, выше предела — красный. "
                    + "До ~55 % шкалы цвет остаётся зелёным, потому что это штатная нагрузка: "
                    + "например для карты с пределом 87 °C зелёными будут до ~71 °C, жёлтыми ~79 °C, "
                    + "оранжевыми ~84 °C и красными с 87 °C; для карты с пределом 100 °C те же 90 °C "
                    + "останутся жёлто-зелёными.\n"
                    + "NVIDIA измеряется через nvidia-smi (загрузка, VRAM, температура, мощность, кулер, процессы). "
                    + "AMD — через sysfs (загрузка, VRAM, температура, мощность; процессы не доступны). "
                    + "Intel — только если ядро отдаёт gpu_busy_percent (новые i915/Arc), иначе загрузка недоступна. "
                    + "Переключатель есть и в попапе виджета, если в системе несколько карт.")
            }
        }
    }
}
