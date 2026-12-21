import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import IslandBackend

Item {
    id: root

    // A left click activated an app; the control center closes so the app is in view.
    signal itemActivated()
    // The item's menu should open at its icon (anchor).
    signal menuRequested(SystemTrayItem item, Item anchor)

    readonly property var userConfig: UserConfig
    readonly property var trayItems: SystemTray.items.values
    readonly property int itemCount: trayItems ? trayItems.length : 0
    readonly property bool hasItems: itemCount > 0

    readonly property color cardAccent: StyleTokens.accent
    readonly property color buttonBg: StyleTokens.cardFill
    readonly property color buttonBgHover: StyleTokens.cardFillHover
    readonly property color buttonBgPressed: StyleTokens.cardFillActive

    // MatteSurface fills the card with StyleTokens.module, often a translucent tint over the panel
    readonly property color cardSurface: Qt.tint(StyleTokens.panel, StyleTokens.module)
    readonly property real cardLuma: 0.2126 * cardSurface.r + 0.7152 * cardSurface.g + 0.0722 * cardSurface.b

    // Mean luminance of each icon source's opaque pixels (-1 = unmeasurable), kept across delegate rebuilds
    property var iconLuma: ({})

    function rememberIconLuma(source, luma) {
        // Pixmap icons get a fresh URL on every update, so keep the cache bounded
        if (Object.keys(iconLuma).length >= 64)
            iconLuma = {};
        iconLuma[source] = luma;
    }

    width: parent ? parent.width : 180
    height: 80

    Rectangle {
        id: cardBg
        anchors.fill: parent
        radius: 10
        color: StyleTokens.clearBlack
        clip: true

        MatteSurface {
            anchors.fill: parent
            radius: parent.radius
        }

        // Clicks anywhere on the card stay on it instead of returning to the island.
        MouseArea {
            anchors.fill: parent
        }

        // Top Header Row
        Item {
            anchors.left: parent.left
            anchors.leftMargin: 14
            anchors.right: parent.right
            anchors.rightMargin: 14
            anchors.top: parent.top
            anchors.topMargin: 11
            height: 20

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Tray"
                    color: StyleTokens.textPrimary
                    font.pixelSize: 12
                    font.family: userConfig.textFontFamily
                    font.weight: Font.DemiBold
                }
            }

            // Item count pill badge
            Rectangle {
                visible: root.hasItems
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: 18
                width: Math.max(18, countText.implicitWidth + 10)
                radius: 9
                color: StyleTokens.cardFillActive
                border.color: StyleTokens.withAlpha(StyleTokens.textPrimary, 0.08)
                border.width: 1

                Text {
                    id: countText
                    anchors.centerIn: parent
                    text: root.itemCount.toString()
                    textFormat: Text.PlainText
                    font.pixelSize: 10
                    font.family: userConfig.textFontFamily
                    font.weight: Font.Bold
                    color: StyleTokens.textSecondary
                }
            }
        }

        // Empty state when no tray items are present
        Row {
            visible: !root.hasItems
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 14
            spacing: 6
            opacity: 0.55

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf115"
                color: StyleTokens.textDisabled
                font.pixelSize: ShellFonts.icon(12)
                font.family: ShellFonts.iconFamily
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "No items"
                color: StyleTokens.textDisabled
                font.pixelSize: 11
                font.family: userConfig.textFontFamily
                font.weight: Font.Medium
            }
        }

        // Content Area: Horizontal Scrolling Tray
        Item {
            visible: root.hasItems
            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            height: 36
            clip: true

            Flickable {
                id: trayFlickable
                anchors.fill: parent
                contentWidth: trayRow.implicitWidth
                contentHeight: height
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.HorizontalFlick
                clip: true

                Row {
                    id: trayRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Repeater {
                        model: root.trayItems

                        delegate: Item {
                            id: trayDelegate
                            width: 34
                            height: 34
                            scale: trayMouse.pressed ? 0.90 : (trayMouse.containsMouse ? 1.08 : 1.0)

                            // A themed icon the theme lacks gives way to a generic one, not Qt's checkerboard
                            readonly property string iconSource: {
                                const icon = modelData.icon || "";
                                const named = icon.startsWith("image://icon/") && !icon.includes("?");
                                if (named && Quickshell.iconPath(icon.substring(13), true) === "")
                                    return Quickshell.iconPath("application-x-executable", true);
                                return icon;
                            }
                            // -1 until measured; the last value holds while a new source is measured
                            property real glyphLuma: root.iconLuma[iconSource] ?? -1
                            // Icon too close in brightness to the card gets a contrasting tile
                            readonly property bool needsTile: glyphLuma >= 0 && Math.abs(glyphLuma - root.cardLuma) < 0.35

                            onIconSourceChanged: lumaProbe.requestPaint()

                            Behavior on scale {
                                NumberAnimation {
                                    duration: 70
                                    easing.type: Easing.OutCubic
                                }
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: 9
                                color: trayMouse.pressed
                                    ? root.buttonBgPressed
                                    : (trayMouse.containsMouse ? root.buttonBgHover : StyleTokens.transparent)
                                border.color: modelData.status === 2
                                    ? root.cardAccent
                                    : (trayMouse.containsMouse ? StyleTokens.withAlpha(StyleTokens.textPrimary, 0.12) : StyleTokens.transparent)
                                border.width: 1

                                Behavior on color {
                                    ColorAnimation { duration: 70 }
                                }

                                Rectangle {
                                    visible: trayDelegate.needsTile
                                    anchors.centerIn: parent
                                    width: trayIcon.width + 6
                                    height: trayIcon.height + 6
                                    radius: 6
                                    color: StyleTokens.textPrimary
                                }

                                Image {
                                    id: trayIcon
                                    anchors.centerIn: parent
                                    width: 20
                                    height: 20
                                    sourceSize: Qt.size(40, 40)
                                    source: trayDelegate.iconSource
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true
                                    smooth: true
                                    mipmap: true
                                }
                            }

                            // Hidden probe: measures each new icon source once at the rendered size
                            Canvas {
                                id: lumaProbe
                                visible: false
                                width: trayIcon.width
                                height: trayIcon.height

                                onAvailableChanged: requestPaint()
                                onImageLoaded: requestPaint()

                                onPaint: {
                                    const source = trayDelegate.iconSource;
                                    let luma = source === "" ? -1 : root.iconLuma[source];
                                    if (luma === undefined) {
                                        if (!isImageLoaded(source) && !isImageError(source)) {
                                            loadImage(source, Qt.size(width, height));
                                            if (!isImageLoaded(source) && !isImageError(source))
                                                return; // async load; onImageLoaded repaints
                                        }

                                        luma = -1;
                                        if (isImageLoaded(source)) {
                                            const ctx = getContext("2d");
                                            ctx.clearRect(0, 0, width, height);
                                            ctx.drawImage(source, 0, 0, width, height);
                                            const px = ctx.getImageData(0, 0, width, height).data;
                                            let sum = 0;
                                            let count = 0;
                                            for (let i = 0; i < px.length; i += 4) {
                                                if (px[i + 3] < 77) // ignore pixels under ~30% alpha
                                                    continue;
                                                sum += 0.2126 * px[i] + 0.7152 * px[i + 1] + 0.0722 * px[i + 2];
                                                count++;
                                            }
                                            if (count > 0)
                                                luma = sum / count / 255;
                                        }
                                        unloadImage(source);
                                        root.rememberIconLuma(source, luma);
                                    }
                                    trayDelegate.glyphLuma = luma;
                                }
                            }

                            MouseArea {
                                id: trayMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                cursorShape: Qt.PointingHandCursor

                                onClicked: function(mouse) {
                                    if (mouse.button === Qt.MiddleButton) {
                                        modelData.secondaryActivate();
                                    } else if (mouse.button === Qt.RightButton || modelData.onlyMenu) {
                                        if (modelData.hasMenu) {
                                            root.menuRequested(modelData, trayDelegate);
                                        } else if (mouse.button === Qt.RightButton) {
                                            modelData.secondaryActivate();
                                        }
                                    } else {
                                        modelData.activate();
                                        root.itemActivated();
                                    }
                                }

                                onWheel: function(wheel) {
                                    if (wheel.angleDelta.y !== 0)
                                        modelData.scroll(wheel.angleDelta.y, false);
                                    else if (wheel.angleDelta.x !== 0)
                                        modelData.scroll(wheel.angleDelta.x, true);
                                }
                            }

                            // Tooltip on hover
                            Rectangle {
                                id: tooltipBox
                                visible: trayMouse.containsMouse && tooltipLabel.text !== ""
                                z: 999
                                anchors.bottom: parent.top
                                anchors.bottomMargin: 4
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: tooltipLabel.implicitWidth + 14
                                height: 20
                                radius: 6
                                color: StyleTokens.prompt
                                border.color: StyleTokens.inputBorder
                                border.width: 1

                                Text {
                                    id: tooltipLabel
                                    anchors.centerIn: parent
                                    text: modelData.tooltipTitle || modelData.title || modelData.id || ""
                                    textFormat: Text.PlainText
                                    color: StyleTokens.textPrimaryBright
                                    font.pixelSize: 10
                                    font.family: userConfig.textFontFamily
                                    font.weight: Font.Medium
                                }
                            }
                        }
                    }
                }
            }

            // Left fade gradient when scrolled
            Rectangle {
                visible: trayFlickable.contentX > 2
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 14
                z: 2
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: StyleTokens.module }
                    GradientStop { position: 1.0; color: StyleTokens.transparent }
                }
            }

            // Right fade gradient when content overflows
            Rectangle {
                visible: trayFlickable.contentWidth > trayFlickable.width && (trayFlickable.contentX < trayFlickable.contentWidth - trayFlickable.width - 2)
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 14
                z: 2
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: StyleTokens.transparent }
                    GradientStop { position: 1.0; color: StyleTokens.module }
                }
            }

            // Wheel scroll support on entire flickable area
            MouseArea {
                anchors.fill: parent
                z: 1
                propagateComposedEvents: true
                acceptedButtons: Qt.NoButton
                onWheel: function(wheel) {
                    trayFlickable.contentX = Math.max(0, Math.min(trayFlickable.contentWidth - trayFlickable.width, trayFlickable.contentX - wheel.angleDelta.y));
                }
            }
        }
    }
}
