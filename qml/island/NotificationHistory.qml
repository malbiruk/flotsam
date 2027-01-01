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
    property NotificationClickGuard clickGuard: null

    signal closeRequested()
    signal notificationDismissRequested(var id)
    signal notificationActionTriggered(var id, string actionKey)

    // The open card, by its notification's id: rows come and go above it.
    property var expandedId: null
    // What it needs beyond a closed card. Kept here: a card scrolled far away is destroyed.
    property real expandedExtra: 0
    // The card that a further click at rest toggles again.
    property var toggledId: null

    // An app's update of the open card moves the ones below it.
    onExpandedExtraChanged: clickGuard.moved()

    function rowOf(id) {
        for (let i = 0; i < itemCount; i++) {
            if (notificationModel.get(i).id === id)
                return i;
        }
        return -1;
    }

    function toggleAgain() {
        const card = listView.itemAtIndex(rowOf(toggledId));
        if (card && card.canToggle && shownHeight(card) > 0)
            card.toggleByClick();
    }

    function shownHeight(card) {
        return Math.min(card.y + card.height, listView.contentY + listView.height)
            - Math.max(card.y, listView.contentY);
    }

    // Forgets the open card when its row is gone, else keeps it in view, unless it was scrolled away.
    function followOpenCard() {
        const row = rowOf(expandedId);
        if (row === -1) {
            expandedId = null;
            return;
        }
        listView.forceLayout();
        const card = listView.itemAtIndex(row);
        if (card && shownHeight(card) > 0)
            listView.positionViewAtIndex(row, ListView.Contain);
    }

    Connections {
        target: root.notificationModel
        function onRowsInserted() {
            root.clickGuard.moved();
            followLater.restart();
        }
        function onRowsRemoved() {
            root.clickGuard.moved();
            followLater.restart();
        }
    }

    // Later: an update can remove a row and insert it again, and the card and the panel change
    // their heights one after the other.
    Timer {
        id: followLater
        interval: 0
        onTriggered: root.followOpenCard()
    }

    readonly property real headerHeight: 28
    readonly property real listTopGap: 9
    readonly property real cardHeight: 49
    readonly property real cardRadius: 10
    readonly property real cardGap: 7
    readonly property int maxVisibleItems: 3
    readonly property real restingListHeight: maxVisibleItems * cardHeight + (maxVisibleItems - 1) * cardGap
    // With it the panel is 420 high.
    readonly property real maximumListHeight: 363
    readonly property int itemCount: notificationModel ? notificationModel.count : 0
    readonly property bool hasNotifications: itemCount > 0
    readonly property real rawListContentHeight: hasNotifications
        ? itemCount * cardHeight + (itemCount - 1) * cardGap
        : 0
    readonly property real listContentHeight: Math.min(rawListContentHeight, restingListHeight)
    readonly property real preferredHeight: headerHeight + listTopGap + Math.min(
        maximumListHeight,
        Math.max(restingListHeight, listContentHeight + (expandedId !== null ? expandedExtra : 0))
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
            onHeightChanged: followLater.restart()
            focus: true
            spacing: root.cardGap

            // The card a key acts on. One that hardly shows is only brought into view.
            function chosenCard() {
                if (currentItem && root.shownHeight(currentItem) < root.cardHeight / 2) {
                    positionViewAtIndex(currentIndex, ListView.Contain);
                    return null;
                }
                return currentItem;
            }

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
                    if (!event.isAutoRepeat)
                        chosenCard()?.enter();
                    event.accepted = true;
                } else if (event.key === Qt.Key_Delete) {
                    if (!event.isAutoRepeat && chosenCard())
                        root.notificationDismissRequested(model.get(currentIndex).id);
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
                height: expanded ? openHeight : root.cardHeight
                clip: expanded
                onHeightChanged: {
                    if (expanded)
                        followLater.restart();
                }
                readonly property bool pressed: cardMouse.pressed && canToggle
                scale: pressed ? 0.98 : 1.0

                // As the panel, so they grow together.
                Behavior on height {
                    NumberAnimation {
                        duration: 170
                        easing.type: Easing.OutQuint
                    }
                }

                Binding {
                    when: delegateItem.expanded
                    target: root
                    property: "expandedExtra"
                    value: delegateItem.openHeight - root.cardHeight
                    restoreMode: Binding.RestoreNone
                }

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
                readonly property var appActions: NotificationText.appActions(model.actions)
                readonly property var openAction: NotificationText.openAction(appActions)
                readonly property bool canOpen: openAction !== null
                // Under the pointer, or chosen with a key or a finger.
                readonly property bool chosen: cardHover.hovered || (index >= 0 && listView.currentIndex === index)
                readonly property real buttonsReserve: 20 + (canOpen ? openButton.width + 6 : 0)
                readonly property real textReserve: chosen ? buttonsReserve : 0

                readonly property bool expanded: root.expandedId !== null && root.expandedId === model.id
                readonly property real openHeight: Math.max(root.cardHeight,
                    Math.min(root.maximumListHeight, details.y + details.implicitHeight + 10))
                // Whether the closed card, with its buttons showing, leaves something out.
                readonly property bool hasMore: titleLine.implicitWidth > closedTexts.width - buttonsReserve
                    || bodyLine.implicitWidth > closedTexts.width - buttonsReserve
                    || NotificationText.hasBreaksOrLinks(bodyText)
                    || appActions.some(action => action.id !== "default")
                readonly property bool canToggle: expanded || hasMore

                function toggle() {
                    root.toggledId = model.id;
                    root.expandedId = expanded ? null : model.id;
                }

                function toggleByClick() {
                    toggle();
                    root.clickGuard.toggled();
                }

                function enter() {
                    if (expanded ? !canOpen : hasMore) {
                        toggle();
                        root.clickGuard.moved();
                        // The pointer rests on something else.
                        root.clickGuard.resting = false;
                    } else if (canOpen) {
                        root.notificationActionTriggered(model.id, "default");
                    }
                }

                MatteSurface {
                    anchors.fill: parent
                    radius: root.cardRadius
                    hovered: delegateItem.chosen
                    pressed: delegateItem.pressed
                }

                Rectangle {
                    anchors.fill: parent
                    radius: root.cardRadius
                    color: StyleTokens.transparent
                    border.color: delegateItem.isCritical ? StyleTokens.danger : StyleTokens.transparent
                    border.width: 1
                }

                Row {
                    id: head
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    anchors.topMargin: 4
                    height: root.cardHeight - 8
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
                        id: closedTexts
                        width: parent.width - 28 - parent.spacing
                        height: parent.height
                        visible: !delegateItem.expanded

                        Text {
                            id: titleLine
                            anchors.top: parent.top
                            anchors.topMargin: delegateItem.bodyText !== "" ? 1 : 8
                            width: parent.width - delegateItem.textReserve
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
                            id: bodyLine
                            visible: delegateItem.bodyText !== ""
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 2
                            width: parent.width - delegateItem.textReserve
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
                    cursorShape: delegateItem.canToggle ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: (mouse) => {
                        if (delegateItem.canToggle) {
                            delegateItem.toggleByClick();
                        } else if (mouse.source !== Qt.MouseEventNotSynthesized) {
                            // A finger has no hover: its tap shows the card's buttons.
                            listView.currentIndex = index;
                            root.clickGuard.moved();
                        }
                    }
                }

                Loader {
                    id: details
                    active: delegateItem.expanded
                    x: head.x + 28 + head.spacing
                    // Its title is where the closed one was.
                    y: head.y + titleLine.y + (titleLine.height - titleLine.contentHeight) / 2
                    width: parent.width - x - 32
                    // Its final height, so nothing in it moves while the card grows.
                    height: delegateItem.openHeight - y - 10
                    sourceComponent: NotificationDetails {
                        title: titleLine.text
                        body: delegateItem.bodyText
                        actions: delegateItem.appActions
                        textFontFamily: root.textFontFamily
                        textTakesClicks: true
                        onActionTriggered: (actionKey) => root.notificationActionTriggered(model.id, actionKey)
                        onTextClicked: delegateItem.toggleByClick()
                        onLinkOpened: root.closeRequested()
                    }
                }

                NotificationDismissButton {
                    id: dismissButton
                    objectName: "dismissButton"

                    visible: delegateItem.expanded || delegateItem.chosen
                    anchors.right: parent.right
                    anchors.rightMargin: 4
                    anchors.verticalCenter: head.verticalCenter
                    onClicked: root.notificationDismissRequested(model.id)
                }

                NotificationActionButton {
                    id: openButton
                    objectName: "openButton"

                    visible: delegateItem.canOpen && delegateItem.chosen && !delegateItem.expanded
                    anchors.right: dismissButton.left
                    anchors.rightMargin: 2
                    anchors.verticalCenter: head.verticalCenter
                    height: 22
                    label: delegateItem.canOpen ? NotificationText.actionLabel(delegateItem.openAction) : ""
                    textFontFamily: root.textFontFamily
                    onClicked: root.notificationActionTriggered(model.id, "default")
                }
            }
        }
    }
}
