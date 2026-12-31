import QtQuick
import IslandBackend

// A button of a notification. All of its colours are decided here.
Rectangle {
    id: root

    signal clicked()

    property string label: ""
    property bool accented: false
    property real maximumLabelWidth: 150
    property string textFontFamily: ""
    readonly property bool hovered: mouse.containsMouse
    readonly property var tint: accented ? StyleTokens.accent : null

    width: labelText.width + 18
    height: 28
    radius: height / 2
    color: mouse.pressed
        ? StyleTokens.accentPressed
        : (tint ? StyleTokens.withAlpha(tint, hovered ? 0.32 : 0.18)
            : (hovered ? StyleTokens.cardFillHover : StyleTokens.cardFillActive))
    border.color: tint
        ? StyleTokens.withAlpha(tint, hovered ? 1 : 0.55)
        : StyleTokens.withAlpha(StyleTokens.textMuted, 0.35)
    border.width: 1

    Text {
        id: labelText
        anchors.centerIn: parent
        width: Math.min(implicitWidth, root.maximumLabelWidth)
        text: root.label
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: StyleTokens.textPrimaryBright
        font.pixelSize: 11
        font.family: root.textFontFamily
        font.weight: Font.DemiBold
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
