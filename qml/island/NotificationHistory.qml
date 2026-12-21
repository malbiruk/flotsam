import QtQuick
import QtQuick.Controls
import QtQuick.Shapes
import Qt5Compat.GraphicalEffects
import Quickshell
import IslandBackend
import "../common/NotificationText.js" as NotificationText
import "../controlcenter"

Item {
    id: root

    readonly property var userConfig: UserConfig

    property var notificationModel: null
    property string iconFontFamily: ShellFonts.iconFamily
    property string textFontFamily: userConfig.textFontFamily
    property string heroFontFamily: userConfig.heroFontFamily

    signal closeRequested()
    signal notificationDismissRequested(var id)
    signal notificationActivated(var id)

    // A row inserted at the top shifts the cards under the pointer; a click right after is not for the card now there.
    function justInserted() { return insertSettle.running; }

    Timer {
        id: insertSettle
        interval: 400
    }

    Connections {
        target: root.notificationModel
        function onRowsInserted() { insertSettle.restart(); }
    }

    readonly property real headerHeight: 28
    readonly property real listTopGap: 9
    readonly property real cardHeight: 49
    readonly property real cardRadius: 10
    readonly property real cardGap: 7
    readonly property int maxVisibleItems: 3
    readonly property int itemCount: notificationModel ? notificationModel.count : 0
    readonly property bool hasNotifications: itemCount > 0
    readonly property real rawListContentHeight: hasNotifications
        ? itemCount * cardHeight + (itemCount - 1) * cardGap
        : 0
    readonly property real listContentHeight: Math.min(
        rawListContentHeight,
        maxVisibleItems * cardHeight + (maxVisibleItems - 1) * cardGap
    )

    Item {
        id: header

        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.headerHeight

        Row {
            anchors.left: parent.left
            anchors.leftMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 1
            spacing: 8

            Item {
                width: 18
                height: 18

                Shape {
                    width: 24
                    height: 24
                    scale: 0.75
                    transformOrigin: Item.TopLeft
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        fillColor: StyleTokens.transparent
                        strokeColor: StyleTokens.textSecondary
                        strokeWidth: 1.8
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin

                        PathSvg {
                            path: "M3.7 8.2V3.9 M3.7 3.9H8 M3.7 3.9l3 3 M4 12a8.3 8.3 0 1 0 2.7-6.1"
                        }
                    }

                    ShapePath {
                        fillColor: StyleTokens.transparent
                        strokeColor: StyleTokens.textSecondary
                        strokeWidth: 1.8
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin

                        PathSvg {
                            path: "M12 7.5V12l3 1.8"
                        }
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Notification History"
                textFormat: Text.PlainText
                color: StyleTokens.textPrimaryBright
                font.pixelSize: 15
                font.family: root.textFontFamily
                font.weight: Font.Bold
                font.letterSpacing: 0.1
            }
        }
    }

    Item {
        id: listViewport

        anchors.top: header.bottom
        anchors.topMargin: root.listTopGap
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true

        Text {
            visible: !root.hasNotifications
            anchors.centerIn: parent
            text: "No notifications"
            textFormat: Text.PlainText
            color: StyleTokens.textMuted
            font.pixelSize: 10
            font.family: root.textFontFamily
            font.weight: Font.Medium
        }

        ListView {
            id: listView

            anchors.fill: parent
            visible: root.hasNotifications
            clip: true
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            model: root.notificationModel
            currentIndex: -1
            focus: true
            spacing: root.cardGap

            Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Down || event.key === Qt.Key_J) {
                    if (count > 0) {
                        currentIndex = (currentIndex + 1) % count;
                        positionViewAtIndex(currentIndex, ListView.Contain);
                    }
                    event.accepted = true;
                } else if (event.key === Qt.Key_Up || event.key === Qt.Key_K) {
                    if (count > 0) {
                        currentIndex = currentIndex <= 0 ? count - 1 : currentIndex - 1;
                        positionViewAtIndex(currentIndex, ListView.Contain);
                    }
                    event.accepted = true;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    if (currentIndex >= 0 && currentIndex < count) {
                        const item = model.get(currentIndex);
                        if (item && item.id !== undefined && NotificationText.openAction(item.actions) !== null) {
                            root.notificationActivated(item.id);
                        }
                    }
                    event.accepted = true;
                } else if (event.key === Qt.Key_Delete) {
                    if (currentIndex >= 0 && currentIndex < count) {
                        const item = model.get(currentIndex);
                        if (item && item.id !== undefined) {
                            root.notificationDismissRequested(item.id);
                        }
                    }
                    event.accepted = true;
                }
            }

            remove: Transition {
                ParallelAnimation {
                    NumberAnimation {
                        property: "opacity"
                        to: 0
                        duration: 100
                        easing.type: Easing.InOutCubic
                    }

                    NumberAnimation {
                        property: "scale"
                        to: 0.94
                        duration: 110
                        easing.type: Easing.InOutCubic
                    }
                }
            }

            removeDisplaced: Transition {
                NumberAnimation {
                    properties: "x,y"
                    duration: 160
                    easing.type: Easing.OutCubic
                }
            }

            ScrollBar.vertical: ScrollBar {
                active: listView.moving || listView.dragging
                policy: ScrollBar.AsNeeded
                width: 3

                contentItem: Rectangle {
                    radius: 1.5
                    color: StyleTokens.textMuted
                }

                background: Rectangle {
                    color: StyleTokens.transparent
                }
            }

            delegate: Item {
                id: delegateItem

                width: listView.width
                height: root.cardHeight
                scale: cardMouse.pressed ? 0.98 : 1.0

                HoverHandler {
                    id: cardHover
                }

                Behavior on scale {
                    NumberAnimation {
                        duration: 70
                        easing.type: Easing.OutCubic
                    }
                }

                readonly property string titleText: model.summary !== ""
                    ? model.summary
                    : "Notification"
                readonly property string bodyText: model.body !== "" && model.body !== model.summary
                    ? model.body
                    : ""
                readonly property bool hasAvatar: (model.imagePath && (model.imagePath.startsWith("/") || model.imagePath.startsWith("file://") || model.imagePath.startsWith("image://")))
                    || (model.appIcon && (model.appIcon.startsWith("/") || model.appIcon.startsWith("file://")))
                readonly property string resolvedAppIcon: {
                    if (model.imagePath && (model.imagePath.startsWith("/") || model.imagePath.startsWith("file://") || model.imagePath.startsWith("image://")))
                        return model.imagePath;
                    if (model.appIcon) {
                        const p = Quickshell.iconPath(model.appIcon, true);
                        if (p !== "") return p;
                        if (model.appIcon.startsWith("/") || model.appIcon.startsWith("file://") || model.appIcon.startsWith("image://")) return model.appIcon;
                    }
                    if (model.imagePath && !model.imagePath.startsWith("/") && !model.imagePath.startsWith("file://") && !model.imagePath.startsWith("image://")) {
                        const p = Quickshell.iconPath(model.imagePath, true);
                        if (p !== "") return p;
                    }
                    if (model.appName) {
                        const p = Quickshell.iconPath(model.appName.toLowerCase(), true);
                        if (p !== "") return p;
                    }
                    return "";
                }
                readonly property string fallbackAppIcon: {
                    if (model.appIcon && !model.appIcon.startsWith("/") && !model.appIcon.startsWith("file://")) {
                        const p = Quickshell.iconPath(model.appIcon, true);
                        if (p !== "") return p;
                    }
                    if (model.appName) {
                        const p = Quickshell.iconPath(model.appName.toLowerCase(), true);
                        if (p !== "") return p;
                    }
                    return "";
                }
                readonly property bool isCritical: model.urgency === 2
                readonly property var openAction: NotificationText.openAction(model.actions)
                readonly property bool canOpen: openAction !== null
                readonly property real openReserve: openButton.visible ? openButton.width + 8 : 0

                MatteSurface {
                    anchors.fill: parent
                    radius: root.cardRadius
                    hovered: cardHover.hovered || (index >= 0 && listView.currentIndex === index)
                    pressed: cardMouse.pressed
                }

                Rectangle {
                    anchors.fill: parent
                    radius: root.cardRadius
                    color: StyleTokens.transparent
                    border.color: delegateItem.isCritical ? StyleTokens.danger : StyleTokens.transparent
                    border.width: 1
                }

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    spacing: 10

                    // Circular App icon or avatar
                    Item {
                        width: 28
                        height: 28
                        anchors.verticalCenter: parent.verticalCenter

                        Rectangle {
                            id: historyAvatarMask
                            anchors.fill: parent
                            radius: 14
                            visible: false
                            layer.enabled: delegateItem.hasAvatar
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: 14
                            color: StyleTokens.cardFillActive
                        }

                        // Avatar image with circular OpacityMask
                        Image {
                            id: historyAvatarImg
                            anchors.fill: parent
                            visible: delegateItem.hasAvatar && status === Image.Ready
                            source: delegateItem.resolvedAppIcon
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            smooth: true
                            mipmap: true
                            sourceSize: Qt.size(56, 56)
                            layer.enabled: delegateItem.hasAvatar && status === Image.Ready
                            layer.effect: OpacityMask {
                                maskSource: historyAvatarMask
                            }
                        }

                        // Standard App icon (fit 18x18 inside 28x28 circle)
                        Image {
                            id: historyAppIconImg
                            anchors.centerIn: parent
                            width: 18
                            height: 18
                            sourceSize: Qt.size(36, 36)
                            visible: !delegateItem.hasAvatar && delegateItem.resolvedAppIcon !== "" && status === Image.Ready
                            source: delegateItem.resolvedAppIcon
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            smooth: true
                            mipmap: true
                        }

                        // Fallback app icon if avatar failed to load (e.g. temporary file deleted)
                        Image {
                            id: historyFallbackAppIconImg
                            anchors.centerIn: parent
                            width: 18
                            height: 18
                            sourceSize: Qt.size(36, 36)
                            visible: delegateItem.hasAvatar && historyAvatarImg.status !== Image.Ready && delegateItem.fallbackAppIcon !== "" && status === Image.Ready
                            source: delegateItem.fallbackAppIcon
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            smooth: true
                            mipmap: true
                        }

                        // Fallback bell icon
                        Text {
                            anchors.centerIn: parent
                            visible: (!historyAvatarImg.visible) && (!historyAppIconImg.visible) && (!historyFallbackAppIconImg.visible)
                            text: "\uf0f3"
                            color: delegateItem.isCritical ? StyleTokens.danger : StyleTokens.textSecondary
                            font.pixelSize: ShellFonts.icon(13)
                            font.family: root.iconFontFamily
                        }

                        // Crisp circular border
                        Rectangle {
                            anchors.fill: parent
                            radius: 14
                            color: StyleTokens.transparent
                            border.color: StyleTokens.withAlpha(StyleTokens.textPrimary, 0.15)
                            border.width: 1
                        }
                    }

                    // Content text
                    Item {
                        width: parent.width - 28 - parent.spacing
                        height: parent.height

                        Text {
                            anchors.top: parent.top
                            anchors.topMargin: delegateItem.bodyText !== "" ? 1 : 8
                            width: parent.width - (delegateItem.bodyText === "" ? delegateItem.openReserve : 0)
                            height: 18
                            text: (model.count && model.count > 1) ? (delegateItem.titleText + "  (" + model.count + ")") : delegateItem.titleText
                            textFormat: Text.PlainText
                            color: StyleTokens.textPrimaryBright
                            font.pixelSize: 14
                            font.family: root.textFontFamily
                            font.weight: Font.Bold
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: delegateItem.bodyText !== ""
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 2
                            width: parent.width - delegateItem.openReserve
                            height: 16
                            text: NotificationText.oneLine(delegateItem.bodyText)
                            textFormat: Text.PlainText
                            color: StyleTokens.textSecondary
                            font.pixelSize: 12
                            font.family: root.textFontFamily
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                        }
                    }
                }

                MouseArea {
                    id: cardMouse
                    objectName: "cardMouse"

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (!root.justInserted()) root.notificationDismissRequested(model.id)
                }

                Rectangle {
                    id: openButton
                    objectName: "openButton"

                    visible: delegateItem.canOpen
                        && (cardHover.hovered || (index >= 0 && listView.currentIndex === index))
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 3
                    height: 22
                    width: openLabel.implicitWidth + 18
                    radius: height / 2
                    color: openMouse.pressed
                        ? StyleTokens.accentPressed
                        : StyleTokens.withAlpha(StyleTokens.accent, openMouse.containsMouse ? 0.32 : 0.18)
                    border.color: openMouse.containsMouse ? StyleTokens.accent : StyleTokens.withAlpha(StyleTokens.accent, 0.55)
                    border.width: 1

                    Text {
                        id: openLabel
                        anchors.centerIn: parent
                        text: delegateItem.canOpen ? NotificationText.openActionLabel(delegateItem.openAction) : ""
                        textFormat: Text.PlainText
                        color: StyleTokens.textPrimaryBright
                        font.pixelSize: 11
                        font.family: root.textFontFamily
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: openMouse
                        objectName: "openMouse"

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (!root.justInserted()) root.notificationActivated(model.id)
                    }
                }
            }
        }
    }
}
