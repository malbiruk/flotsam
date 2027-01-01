import QtQuick
import IslandBackend

// The x that deletes a notification, in the list and in the open popup.
Item {
    id: root

    signal clicked()

    implicitWidth: 24
    implicitHeight: 28

    Text {
        anchors.centerIn: parent
        text: "\u{F0156}"
        textFormat: Text.PlainText
        color: mouse.containsMouse ? StyleTokens.textPrimary : StyleTokens.textMuted
        font.family: ShellFonts.iconFamily
        font.pixelSize: ShellFonts.icon(14)
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
