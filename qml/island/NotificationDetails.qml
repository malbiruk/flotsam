import QtQuick
import IslandBackend
import "../common/NotificationText.js" as NotificationText

// A notification in full, in the list and in the open popup: its text, which scrolls when it has
// less room than it needs, and below it all of the app's buttons.
Item {
    id: root

    default property alias moreContent: textColumn.data
    property string title: ""
    property string body: ""
    // As NotificationText.appActions returns them.
    property var actions: []
    property string textFontFamily: ""
    property bool textTakesClicks: false

    signal actionTriggered(string actionKey)
    signal textClicked()
    signal linkOpened()

    implicitHeight: textColumn.implicitHeight + (actions.length > 0 ? buttons.implicitHeight + 18 : 0)

    Flickable {
        id: flickable
        width: root.width
        height: Math.max(0, root.height - (root.actions.length > 0 ? buttons.implicitHeight + 8 : 0))
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: textColumn.implicitHeight
        interactive: contentHeight > height

        // Under the texts, which take only the clicks on links.
        MouseArea {
            anchors.fill: textColumn
            visible: root.textTakesClicks
            cursorShape: Qt.PointingHandCursor
            onClicked: root.textClicked()
        }

        Column {
            id: textColumn
            width: flickable.width
            spacing: 8

            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: root.title
                color: StyleTokens.textPrimaryBright
                font.pixelSize: 14
                font.family: root.textFontFamily
                font.weight: Font.Bold
                font.letterSpacing: -0.1
                wrapMode: Text.Wrap
            }

            Text {
                visible: root.body !== ""
                width: parent.width
                // Line breaks kept; http(s) links clickable, opened scoped.
                text: NotificationText.toStyledText(root.body)
                textFormat: Text.StyledText
                linkColor: StyleTokens.accent
                onLinkActivated: function(link) {
                    if (/^https?:\/\//i.test(link)) {
                        SystemServices.launchDetached(["xdg-open", link]);
                        root.linkOpened();
                    }
                }
                color: StyleTokens.textSecondary
                font.pixelSize: 12
                font.family: root.textFontFamily
                font.weight: Font.Normal
                lineHeight: 1.2
                wrapMode: Text.Wrap
            }
        }
    }

    Flow {
        id: buttons
        anchors.top: flickable.bottom
        anchors.topMargin: 8
        width: root.width
        spacing: 8

        Repeater {
            model: root.actions
            delegate: NotificationActionButton {
                height: 30
                label: NotificationText.actionLabel(modelData)
                maximumLabelWidth: buttons.width - 18
                textFontFamily: root.textFontFamily
                onClicked: root.actionTriggered(modelData.id)
            }
        }
    }
}
