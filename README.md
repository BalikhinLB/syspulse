# SysPulse — системный монитор для панели KDE Plasma 6

Показывает в панели строку вида:

```
GPU ▍74%  VRAM ▍23/24G  CPU ▍37%  RAM ▍ 7/31G
```

Загрузка GPU (util), видеопамять, CPU и RAM; перед каждой цифрой —
столбик-индикатор: высота и цвет (зелёный → красный) по загруженности.
Цифры фиксированной ширины — при обновлении ничего не прыгает.
При наведении — тултип с температурой и списком процессов, держащих VRAM.
**Клик по виджету** открывает попап: полосы по всем метрикам, энергопотребление,
кулер, загрузка по ядрам CPU, кэш/swap, топ процессов (VRAM и RAM), переключатель
видеокарты (если их несколько) и кнопка паузы.

## Из чего состоит

| Файл | Назначение |
|---|---|
| `io.github.balikhinlb.syspulse/metadata.json` | Описание пакета Plasma 6 (`X-Plasma-API-Minimum-Version: 6.0`) |
| `io.github.balikhinlb.syspulse/contents/ui/main.qml` | `PlasmoidItem`: компакт-репрезентация на панели, попап по клику, опрос и расчёт метрик |
| `io.github.balikhinlb.syspulse/contents/ui/RunCommand.qml` | Обёртка над data-движком `executable` (запуск команд из QML в Plasma 6) |
| `io.github.balikhinlb.syspulse/contents/ui/Gauge.qml` | Вертикальный индикатор загруженности (столбик перед цифрами) |
| `io.github.balikhinlb.syspulse/contents/ui/StatBar.qml` | Строка попапа: метка + цветная полоса + значение |
| `io.github.balikhinlb.syspulse/contents/scripts/syspulse.sh` | Сенсор: `nvidia-smi` (NVIDIA) или sysfs `/sys/class/drm` (AMD/Intel), `/proc/stat` (CPU и по ядрам), `/proc/meminfo` (RAM/swap), `ps` (топы); вывод в формате `ключ=значение` |
| `io.github.balikhinlb.syspulse/contents/scripts/gpu-scan.sh` | Список видеокарт системы (nvidia-smi + sysfs) — для переключателя в попапе и диалоге настроек |
| `io.github.balikhinlb.syspulse/contents/config/main.xml` | Схема настроек (kcfg): интервалы, выбор GPU, что показывать |
| `io.github.balikhinlb.syspulse/contents/config/config.qml` | Каталог диалога «Настроить виджет…» |
| `io.github.balikhinlb.syspulse/contents/ui/configGeneral.qml` | Форма настроек (`KCM.SimpleKCM`) |

Скрипт — чистый сенсор (~25–55 мс): CPU-счётчики отдаются сырыми, проценты считает
`main.qml` как дельту между соседними опросами (снимок хранится в памяти, диск не трогается).
Списки процессов (для тултипа и попапа) запрашиваются реже — раз в `procEveryMs`.
Если `syspulse.sh` не запустился, QML переходит на резервную команду `nvidia-smi`
напрямую (без CPU/RAM).

## Сборка

Сборки как таковой нет: весь виджет — это QML и bash-скрипт, компилятор не нужен.
«Сборка» сводится к копированию каталога `io.github.balikhinlb.syspulse/` в каталог
пакетов Plasma пользователя — это делает `install.sh`.

## Как запустить

1. **Установить (скопировать в Plasma):**

   ```bash
   ./install.sh
   ```

   Виджет попадёт в `~/.local/share/plasma/plasmoids/io.github.balikhinlb.syspulse`.

2. **Добавить на панель:** правый клик по панели → **«Добавить виджеты…»** →
   найти **SysPulse** и перетащить его на панель.

3. **Если виджета нет в списке** (или код уже был установлен и обновлён):

   ```bash
   kpackagetool6 -t Plasma/Applet --upgrade io.github.balikhinlb.syspulse
   ```

   Если изменений всё равно не видно — перезапустить панель (мигнёт на секунду):

   ```bash
   plasmashell --replace &
   ```

   Крайний вариант — выход и вход в сессию.

4. **Проверить:** на панели строка `GPU ▍… VRAM ▍… CPU ▍… RAM ▍…` со столбиками;
   наведение — тултип; клик по виджету — попап с подробностями; клик мимо попапа — закрытие.

5. **После правок в коде — перенести изменения:**

   ```bash
   ./install.sh && kpackagetool6 -t Plasma/Applet --upgrade io.github.balikhinlb.syspulse
   ```

   Если Plasma не подхватила обновление на лету — пункт 3 (`plasmashell --replace &`).

## Настройка

Правый клик по виджету → **«Настроить SysPulse…»** (штатный диалог Plasma):

- **Видеокарта** — «Авто» или конкретная карта из обнаруженных (список собирает
  `gpu-scan.sh`); если в системе несколько GPU, карта переключается и прямо в попапе;
- **Интервал опроса** (мс) и **частота обновления списков процессов**;
- **что показывать на панели**: VRAM, температуру, CPU, RAM. Галка температуры добавляет
  в строку блок `T ▍74°` сразу после загрузки GPU (столбик по шкале 0–100 °C; `—` если у карты нет
  доступного датчика — такое бывает на части AMD/Intel).

Поддерживаются три вендора:

| Вендор | Чем измеряется | Что доступно |
|---|---|---|
| NVIDIA | `nvidia-smi` | загрузка, VRAM, температура, мощность, кулер, процессы с VRAM |
| AMD (`amdgpu`) | sysfs `/sys/class/drm` | загрузка, VRAM, температура, мощность (процессы — нет) |
| Intel | sysfs (`gpu_busy_percent`) | загрузка — только на новых i915/Arc; старые iGPU без счётчика не поддерживаются |

Выбор GPU задаётся настройкой `gpuVendor`/`gpuIndex`; для автоматического режима
(«Авто») порядок: NVIDIA → AMD → Intel. Прежний способ через переменную окружения
тоже работает: `GPU_MONITOR_INDEX=1` в `~/.config/environment.d/syspulse.conf`.

## Удаление

```bash
kpackagetool6 -t Plasma/Applet --remove io.github.balikhinlb.syspulse
```

## Требования

Plasma 6 (проверено на 6.8.4), модуль `org.kde.plasma.plasma5support` (ставится с
plasma6 по умолчанию в Arch/CachyOS). Для GPU: `nvidia-smi` (драйвер NVIDIA) или
`amdgpu`-совместимый sysfs (AMD); Intel — на новых ядрах i915/Arc. Без GPU виджет
продолжает показывать CPU и RAM.

## Лицензия

MIT — см. [LICENSE](LICENSE).
