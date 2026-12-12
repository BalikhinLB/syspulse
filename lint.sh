#!/usr/bin/env bash
# Проверка QML. Важно: нужен qmllint из Qt6 — Qt5-версия (/usr/bin/qmllint на Arch)
# не видит типы Qt Quick Controls 6 и молчит даже на несуществующих свойствах,
# которые в рантайме роняют всю страницу настроек.
set -u

QMLLINT=""
for c in /usr/lib/qt6/bin/qmllint qmllint-qt6 qmllint; do
    if command -v "$c" >/dev/null 2>&1 && "$c" --version 2>/dev/null | grep -q '^qmllint 6'; then
        QMLLINT="$c"; break
    fi
done
if [[ -z "$QMLLINT" ]]; then
    echo "qmllint 6 не найден (проверь /usr/lib/qt6/bin/qmllint)" >&2
    exit 2
fi

IMPORTS="/usr/lib/qt6/qml"
[[ -d /usr/lib/qml ]] && IMPORTS="/usr/lib/qml"

DIR="$(cd "$(dirname "$0")" && pwd)/io.github.balikhinlb.syspulse"
fails=0
while IFS= read -r f; do
    out=$("$QMLLINT" -I "$IMPORTS" "$f" 2>&1)
    if grep -qE "Could not find property|not defined|Error:" <<<"$out"; then
        echo "ОШИБКА: $f"
        grep -E "Could not find property|not defined|Error:" <<<"$out" | sed 's/^/  /'
        fails=$((fails + 1))
    elif [[ -n "$out" ]]; then
        echo "замечания: $f"
        sed 's/^/  /' <<<"$out"
    fi
done < <(find "$DIR/contents" -name '*.qml')

echo "qmllint: $($QMLLINT --version | head -n1), ошибок: $fails"
exit "$fails"
