import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

/// Строка попапа: метка, цветная полоса заполнения, значение.
RowLayout {
    id: bar

    required property string label
    required property real fraction      // 0..1
    property string valueText: ""
    property color barColor: Kirigami.Theme.highlightColor

    spacing: Kirigami.Units.smallSpacing

    Text {
        text: bar.label
        color: Kirigami.Theme.textColor
        font: Kirigami.Theme.defaultFont
        Layout.preferredWidth: 52
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 8
        radius: 4
        color: Qt.alpha(Kirigami.Theme.disabledTextColor, 0.3)
        Rectangle {
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
            radius: parent.radius
            width: parent.width * Math.max(0, Math.min(1, bar.fraction))
            color: bar.barColor
            Behavior on width { NumberAnimation { duration: 300; easing.type: Easing.OutQuad } }
        }
    }

    Text {
        text: bar.valueText
        color: Kirigami.Theme.textColor
        font: Kirigami.Theme.defaultFont
    }
}
