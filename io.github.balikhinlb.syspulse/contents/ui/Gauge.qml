import QtQuick
import org.kde.kirigami as Kirigami

/// Вертикальный индикатор загруженности: заполняется снизу вверх,
/// цвет (fillColor) задаёт вызывающая сторона.
Rectangle {
    id: gauge

    property real fraction: 0              // 0..1
    property color fillColor: Kirigami.Theme.neutralTextColor

    implicitWidth: 5
    implicitHeight: 14
    radius: 2
    // фон-«трек» — тусклый цвет темы
    color: Qt.alpha(Kirigami.Theme.disabledTextColor, 0.3)

    Rectangle {
        anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
        radius: parent.radius
        height: parent.height * Math.max(0, Math.min(1, gauge.fraction))
        color: gauge.fillColor
        Behavior on height { NumberAnimation { duration: 350; easing.type: Easing.OutQuad } }
    }
}
