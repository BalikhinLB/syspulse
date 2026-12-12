#!/usr/bin/env bash
# Установка виджета «SysPulse» в Plasma 6.
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)/io.github.balikhinlb.syspulse"
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/plasma/plasmoids/io.github.balikhinlb.syspulse"

mkdir -p "$DEST"
cp -r "$SRC"/. "$DEST"/
chmod +x "$DEST/contents/scripts/syspulse.sh"

echo "Установлено в: $DEST"
kpackagetool6 -t Plasma/Applet --list 2>/dev/null | grep -q io.github.balikhinlb.syspulse \
    && echo "Plasma видит виджет." || echo "Виджет не найден kpackagetool6 — перезапустите plasmashell."
echo
echo "Добавить на панель: правый клик по панели → «Добавить виджеты…» → SysPulse"
echo "Или перезапустить панель: plasmashell --replace &"
