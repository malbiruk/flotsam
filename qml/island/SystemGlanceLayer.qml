pragma ComponentBehavior: Bound

import QtQuick
import IslandBackend
import Quickshell.Widgets

FocusScope {
    id: root

    property bool showCondition: false
    property string iconFontFamily: ""
    property string textFontFamily: ""
    property string heroFontFamily: ""

    signal closeRequested()
    signal openCalendarRequested()
    signal openWeatherRequested()

    readonly property real contentHeight: mainCol.implicitHeight + 28

    focus: root.showCondition
    activeFocusOnTab: true
    anchors.fill: parent
    anchors.margins: 14
    opacity: showCondition ? 1 : 0
    visible: opacity > 0.01

    Behavior on opacity {
        NumberAnimation {
            duration: root.showCondition ? Math.round(StyleTokens.durationStandard * 0.6) : Math.round(StyleTokens.durationFast * 0.6)
            easing.type: Easing.InOutQuad
        }
    }

    onShowConditionChanged: {
        if (showCondition) {
            forceActiveFocus();
            SystemGlance.checkUpdatesAsync();
        }
    }

    Keys.onEscapePressed: function(event) {
        root.closeRequested();
        event.accepted = true;
    }

    // Activate the on-demand system glance sampler ONLY when this layer is visible
    Binding {
        target: SystemGlance
        property: "active"
        value: root.showCondition
    }

    Column {
        id: mainCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: 10

        // ==========================================
        // 1. Top Identity / Profile Header
        // ==========================================
        Item {
            id: headerItem
            width: parent.width
            height: 40
            z: 100

            Item {
                id: userProfileContainer
                anchors.left: parent.left
                anchors.right: updatesBadge.visible ? updatesBadge.left : parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                height: 38
                clip: true

                // Avatar / Monogram (True circular clipping via ClippingRectangle)
                ClippingRectangle {
                    id: avatarContainer
                    width: 38
                    height: 38
                    radius: 19
                    color: StyleTokens.cardFillActive
                    border.width: 1
                    border.color: avatarHover.containsMouse ? StyleTokens.accent : StyleTokens.inputBorder
                    antialiasing: true
                    contentUnderBorder: true
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter

                    Image {
                        id: avatarImg
                        anchors.fill: parent
                        visible: (SystemGlance.avatarPath || "") !== "" && status === Image.Ready
                        source: {
                            const p = SystemGlance.avatarPath || "";
                            if (!p) return "";
                            if (p.startsWith("/") && !p.startsWith("file://"))
                                return "file://" + p;
                            return p;
                        }
                        fillMode: Image.PreserveAspectCrop
                        smooth: true
                        mipmap: true
                        asynchronous: false
                        sourceSize: Qt.size(96, 96)
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: (SystemGlance.avatarPath || "") === "" || avatarImg.status !== Image.Ready
                        text: (SystemGlance.userName && SystemGlance.userName.length > 0)
                            ? SystemGlance.userName.charAt(0).toUpperCase()
                            : "U"
                        textFormat: Text.PlainText
                        color: StyleTokens.accent
                        font.family: root.heroFontFamily
                        font.pixelSize: 16
                        font.weight: Font.Bold
                    }

                    // Hover hint overlay
                    Rectangle {
                        anchors.fill: parent
                        radius: 19
                        color: Qt.rgba(0, 0, 0, 0.4)
                        opacity: avatarHover.containsMouse ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity { NumberAnimation { duration: 90 } }

                        Text {
                            anchors.centerIn: parent
                            text: "\uf030" // Camera icon
                            font.family: root.iconFontFamily
                            font.pixelSize: ShellFonts.icon(13)
                            color: "#ffffff"
                        }
                    }

                    MouseArea {
                        id: avatarHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SystemGlance.openAvatarDirectory()
                    }

                    DropArea {
                        anchors.fill: parent
                        onDropped: (drop) => {
                            let path = "";
                            if (drop.hasUrls && drop.urls.length > 0) {
                                path = drop.urls[0].toString();
                            } else if (drop.hasText) {
                                path = drop.text.trim();
                            }
                            // Saved through UserConfig; the glance follows the file.
                            if (path !== "")
                                UserConfig.avatarPath = path;
                        }
                    }
                }

                // User details
                Column {
                    anchors.left: avatarContainer.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Row {
                        width: parent.width
                        spacing: 4

                        Text {
                            id: userNameText
                            text: SystemGlance.userName || "User"
                            textFormat: Text.PlainText
                            color: StyleTokens.textPrimaryBright
                            font.family: root.heroFontFamily
                            font.pixelSize: 13
                            font.weight: Font.Bold
                            elide: Text.ElideRight
                        }

                        Text {
                            text: "@" + (SystemGlance.hostName || "linux")
                            textFormat: Text.PlainText
                            color: StyleTokens.textSecondary
                            font.family: root.textFontFamily
                            font.pixelSize: 11
                            anchors.baseline: userNameText.baseline
                            width: Math.max(0, parent.width - userNameText.implicitWidth - 4)
                            elide: Text.ElideRight
                        }
                    }

                    Row {
                        id: systemRow
                        width: parent.width
                        spacing: 6

                        Row {
                            id: uptimeRow
                            spacing: 4

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "\uf017"
                                color: StyleTokens.textMuted
                                font.family: root.iconFontFamily
                                font.pixelSize: ShellFonts.icon(10)
                            }

                            Text {
                                text: SystemGlance.uptimeText || "0m"
                                textFormat: Text.PlainText
                                color: StyleTokens.textMuted
                                font.family: root.textFontFamily
                                font.pixelSize: 10
                            }
                        }

                        Text {
                            id: uptimeDot
                            text: "•"
                            color: StyleTokens.textMuted
                            font.family: root.textFontFamily
                            font.pixelSize: 8
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Row {
                            spacing: 4

                            Text {
                                id: kernelIcon
                                anchors.verticalCenter: parent.verticalCenter
                                text: "\uf17c"
                                color: StyleTokens.textMuted
                                font.family: root.iconFontFamily
                                font.pixelSize: ShellFonts.icon(10)
                            }

                            Text {
                                text: SystemGlance.kernelRelease || "Linux"
                                textFormat: Text.PlainText
                                color: StyleTokens.textMuted
                                font.family: root.textFontFamily
                                font.pixelSize: 10
                                width: Math.max(0, systemRow.width - uptimeRow.width - uptimeDot.implicitWidth - kernelIcon.implicitWidth - 16)
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }

            // Updates Badge (Interactive)
            Rectangle {
                id: updatesBadge
                visible: (SystemGlance.pendingUpdatesCount || 0) > 0
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                height: 26
                width: updatesContentRow.implicitWidth + 16
                radius: 13
                color: updatesHover.containsMouse ? StyleTokens.cardFillHover : StyleTokens.cardFill
                border.width: 1
                border.color: updatesHover.containsMouse ? StyleTokens.accent : StyleTokens.inputBorder

                Behavior on border.color { ColorAnimation { duration: 90 } }
                Behavior on color { ColorAnimation { duration: 90 } }

                Row {
                    id: updatesContentRow
                    anchors.centerIn: parent
                    spacing: 5

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf1b2" // package cube
                        font.family: root.iconFontFamily
                        font.pixelSize: ShellFonts.icon(10)
                        color: StyleTokens.accent
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: SystemGlance.pendingUpdatesCount + (SystemGlance.pendingUpdatesCount === 1 ? " update" : " updates")
                        textFormat: Text.PlainText
                        font.family: root.heroFontFamily
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: StyleTokens.accent
                    }
                }

                MouseArea {
                    id: updatesHover
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: (mouse) => {
                        if (mouse.button === Qt.RightButton) {
                            SystemGlance.checkUpdatesAsync(true);
                        } else {
                            SystemGlance.launchUpdateTerminal();
                        }
                    }
                }
            }
        }

        // ==========================================
        // 2. 2x2 Metric Cards Grid
        // ==========================================
        Grid {
            id: metricGrid
            width: parent.width
            columns: 2
            spacing: 8

            // --------------------
            // Card 1: CPU Card
            // --------------------
            Rectangle {
                width: Math.floor((metricGrid.width - metricGrid.spacing) / 2)
                height: 76
                radius: 10
                color: StyleTokens.cardFill
                border.width: 1
                border.color: StyleTokens.inputBorder

                // Clicks anywhere on the card stay on it instead of returning to the island.
                MouseArea {
                    anchors.fill: parent
                }

                Column {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    Item {
                        width: parent.width
                        height: 18

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            Text {
                                text: "\uf2db"
                                font.family: root.iconFontFamily
                                font.pixelSize: ShellFonts.icon(11)
                                color: StyleTokens.accent
                            }

                            Text {
                                text: "CPU"
                                font.family: root.heroFontFamily
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                color: StyleTokens.textPrimaryBright
                            }
                        }

                        Rectangle {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            height: 18
                            width: cpuTempText.implicitWidth + 10
                            radius: 9
                            color: StyleTokens.withAlpha(
                                (SystemGlance.cpuTemperature || 0) >= 80 ? StyleTokens.danger
                                : ((SystemGlance.cpuTemperature || 0) >= 65 ? StyleTokens.warning : StyleTokens.success),
                                0.18
                            )

                            Text {
                                id: cpuTempText
                                anchors.centerIn: parent
                                text: (SystemGlance.cpuTemperature || 0) + "°C"
                                textFormat: Text.PlainText
                                font.family: root.textFontFamily
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                font.features: ({ "tnum": 1 })
                                color: (SystemGlance.cpuTemperature || 0) >= 80 ? StyleTokens.danger
                                    : ((SystemGlance.cpuTemperature || 0) >= 65 ? StyleTokens.warning : StyleTokens.success)
                            }
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: 8

                        Text {
                            text: Math.round(SystemGlance.cpuUsage || 0) + "%"
                            textFormat: Text.PlainText
                            font.family: root.heroFontFamily
                            font.pixelSize: 18
                            font.weight: Font.Bold
                            font.features: ({ "tnum": 1 })
                            color: StyleTokens.textPrimaryBright
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: SystemGlance.cpuModel || "Processor"
                            textFormat: Text.PlainText
                            font.family: root.textFontFamily
                            font.pixelSize: 10
                            color: StyleTokens.textSecondary
                            elide: Text.ElideRight
                            width: parent.width - 55
                        }
                    }

                    // Progress Bar
                    Rectangle {
                        width: parent.width
                        height: 4
                        radius: 2
                        color: StyleTokens.cardFillHover

                        Rectangle {
                            height: parent.height
                            radius: 2
                            width: Math.max(4, parent.width * Math.min(1.0, (SystemGlance.cpuUsage || 0) / 100.0))
                            color: (SystemGlance.cpuUsage || 0) >= 85 ? StyleTokens.danger
                                : ((SystemGlance.cpuUsage || 0) >= 60 ? StyleTokens.warning : StyleTokens.accent)

                            Behavior on width {
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }
                        }
                    }
                }
            }

            // --------------------
            // Card 2: Memory (RAM) Card
            // --------------------
            Rectangle {
                width: Math.floor((metricGrid.width - metricGrid.spacing) / 2)
                height: 76
                radius: 10
                color: StyleTokens.cardFill
                border.width: 1
                border.color: StyleTokens.inputBorder

                // Clicks anywhere on the card stay on it instead of returning to the island.
                MouseArea {
                    anchors.fill: parent
                }

                Column {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    Item {
                        width: parent.width
                        height: 18

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            Text {
                                text: "\u{F035B}" // nf-md-memory (FA5 U+F538 isn't in Nerd Fonts)
                                font.family: root.iconFontFamily
                                font.pixelSize: ShellFonts.icon(11)
                                color: "#af52de"
                            }

                            Text {
                                text: "Memory"
                                font.family: root.heroFontFamily
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                color: StyleTokens.textPrimaryBright
                            }
                        }

                        Rectangle {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            height: 18
                            width: memPercentText.implicitWidth + 10
                            radius: 9
                            color: StyleTokens.withAlpha("#af52de", 0.18)

                            Text {
                                id: memPercentText
                                anchors.centerIn: parent
                                text: Math.round(SystemGlance.memoryUsagePercent || 0) + "%"
                                textFormat: Text.PlainText
                                font.family: root.textFontFamily
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                font.features: ({ "tnum": 1 })
                                color: "#af52de"
                            }
                        }
                    }

                    Item {
                        width: parent.width
                        height: 18

                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: SystemGlance.memoryText || "0 / 0 GB"
                            textFormat: Text.PlainText
                            font.family: root.heroFontFamily
                            font.pixelSize: 14
                            font.weight: Font.Bold
                            font.features: ({ "tnum": 1 })
                            color: StyleTokens.textPrimaryBright
                        }

                        Text {
                            visible: !!SystemGlance.hasSwap
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Swap " + Math.round(SystemGlance.swapUsagePercent || 0) + "%"
                            textFormat: Text.PlainText
                            font.family: root.textFontFamily
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                            color: StyleTokens.textSecondary
                        }
                    }

                    // Progress Bar
                    Rectangle {
                        width: parent.width
                        height: 4
                        radius: 2
                        color: StyleTokens.cardFillHover

                        Rectangle {
                            height: parent.height
                            radius: 2
                            width: Math.max(4, parent.width * Math.min(1.0, (SystemGlance.memoryUsagePercent || 0) / 100.0))
                            color: "#af52de"

                            Behavior on width {
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }
                        }
                    }
                }
            }

            // --------------------
            // Card 3: Network Throughput Card
            // --------------------
            Rectangle {
                width: Math.floor((metricGrid.width - metricGrid.spacing) / 2)
                height: 76
                radius: 10
                color: StyleTokens.cardFill
                border.width: 1
                border.color: StyleTokens.inputBorder

                // Clicks anywhere on the card stay on it instead of returning to the island.
                MouseArea {
                    anchors.fill: parent
                }

                Column {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 5

                    Item {
                        width: parent.width
                        height: 18

                        Row {
                            anchors.left: parent.left
                            anchors.right: vpnBadge.visible ? vpnBadge.left : parent.right
                            anchors.rightMargin: vpnBadge.visible ? 6 : 0
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            Text {
                                text: "\uf1eb"
                                font.family: root.iconFontFamily
                                font.pixelSize: ShellFonts.icon(11)
                                color: "#0a84ff"
                            }

                            Text {
                                text: SystemGlance.networkInterface || "Offline"
                                textFormat: Text.PlainText
                                font.family: root.heroFontFamily
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                color: StyleTokens.textPrimaryBright
                                elide: Text.ElideRight
                                width: Math.min(implicitWidth, parent.width - 20)
                            }
                        }

                        Rectangle {
                            id: vpnBadge
                            visible: !!SystemGlance.vpnActive
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            height: 18
                            width: vpnText.implicitWidth + 10
                            radius: 9
                            color: StyleTokens.withAlpha(StyleTokens.success, 0.18)

                            Text {
                                id: vpnText
                                anchors.centerIn: parent
                                text: "VPN"
                                font.family: root.textFontFamily
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                color: StyleTokens.success
                            }
                        }
                    }

                    // Speeds row
                    Row {
                        width: parent.width
                        spacing: 12

                        Row {
                            spacing: 3
                            Text {
                                text: "↓"
                                font.family: root.textFontFamily
                                font.pixelSize: 12
                                font.weight: Font.Bold
                                color: StyleTokens.success
                            }
                            Text {
                                text: SystemGlance.downloadSpeedText ? SystemGlance.downloadSpeedText.replace("↓ ", "") : "0 B/s"
                                textFormat: Text.PlainText
                                font.family: root.heroFontFamily
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                                color: StyleTokens.textPrimaryBright
                            }
                        }

                        Row {
                            spacing: 3
                            Text {
                                text: "↑"
                                font.family: root.textFontFamily
                                font.pixelSize: 12
                                font.weight: Font.Bold
                                color: "#0a84ff"
                            }
                            Text {
                                text: SystemGlance.uploadSpeedText ? SystemGlance.uploadSpeedText.replace("↑ ", "") : "0 B/s"
                                textFormat: Text.PlainText
                                font.family: root.heroFontFamily
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                                color: StyleTokens.textPrimaryBright
                            }
                        }
                    }

                    Text {
                        text: "IP: " + (SystemGlance.ipAddress || "127.0.0.1")
                        textFormat: Text.PlainText
                        font.family: root.textFontFamily
                        font.pixelSize: 10
                        color: StyleTokens.textSecondary
                        elide: Text.ElideRight
                        width: parent.width
                    }
                }
            }

            // --------------------
            // Card 4: GPU / Disk Card
            // --------------------
            Rectangle {
                width: Math.floor((metricGrid.width - metricGrid.spacing) / 2)
                height: 76
                radius: 10
                color: StyleTokens.cardFill
                border.width: 1
                border.color: StyleTokens.inputBorder

                // Clicks anywhere on the card stay on it instead of returning to the island.
                MouseArea {
                    anchors.fill: parent
                }

                Column {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    Item {
                        width: parent.width
                        height: 18

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            Text {
                                text: "\uf0a0"
                                font.family: root.iconFontFamily
                                font.pixelSize: ShellFonts.icon(11)
                                color: StyleTokens.warning
                            }

                            Text {
                                text: "Storage"
                                font.family: root.heroFontFamily
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                color: StyleTokens.textPrimaryBright
                            }
                        }

                        Rectangle {
                            visible: !SystemGlance.homeDiskAvailable
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            height: 18
                            width: diskPercentText.implicitWidth + 10
                            radius: 9
                            color: StyleTokens.withAlpha(StyleTokens.warning, 0.18)

                            Text {
                                id: diskPercentText
                                anchors.centerIn: parent
                                text: Math.round(SystemGlance.diskUsagePercent || 0) + "%"
                                textFormat: Text.PlainText
                                font.family: root.textFontFamily
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                color: StyleTokens.warning
                            }
                        }
                    }

                    Row {
                        visible: !SystemGlance.homeDiskAvailable
                        width: parent.width
                        spacing: 8

                        Text {
                            text: SystemGlance.diskText || "0 / 0 GB"
                            textFormat: Text.PlainText
                            font.family: root.heroFontFamily
                            font.pixelSize: 14
                            font.weight: Font.Bold
                            color: StyleTokens.textPrimaryBright
                        }
                    }

                    // Progress Bar
                    Rectangle {
                        visible: !SystemGlance.homeDiskAvailable
                        width: parent.width
                        height: 4
                        radius: 2
                        color: StyleTokens.cardFillHover

                        Rectangle {
                            height: parent.height
                            radius: 2
                            width: Math.max(4, parent.width * Math.min(1.0, (SystemGlance.diskUsagePercent || 0) / 100.0))
                            color: StyleTokens.warning

                            Behavior on width {
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }
                        }
                    }

                    // Home sits on its own filesystem: two compact rows replace the big text and bar.
                    Column {
                        visible: SystemGlance.homeDiskAvailable
                        width: parent.width
                        spacing: 4

                        // Inline components don't see the file's ids (root), so the font is passed in.
                        component DiskRow: Item {
                            id: diskRow
                            property string label
                            property string valueText
                            property real percent
                            property string fontFamily

                            width: parent.width
                            height: 14

                            Text {
                                id: rowLabel
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: 40
                                text: diskRow.label
                                textFormat: Text.PlainText
                                font.family: diskRow.fontFamily
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                color: StyleTokens.textPrimaryBright
                            }

                            Text {
                                id: rowValue
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: 84
                                horizontalAlignment: Text.AlignRight
                                text: diskRow.valueText
                                textFormat: Text.PlainText
                                font.family: diskRow.fontFamily
                                font.pixelSize: 10
                                color: StyleTokens.textSecondary
                            }

                            Rectangle {
                                anchors.left: rowLabel.right
                                anchors.leftMargin: 6
                                anchors.right: rowValue.left
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                height: 4
                                radius: 2
                                color: StyleTokens.cardFillHover

                                Rectangle {
                                    height: parent.height
                                    radius: 2
                                    width: Math.max(4, parent.width * Math.min(1.0, (diskRow.percent || 0) / 100.0))
                                    color: StyleTokens.warning

                                    Behavior on width {
                                        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                                    }
                                }
                            }
                        }

                        DiskRow {
                            label: "System"
                            valueText: SystemGlance.diskText || "0 / 0 GB"
                            percent: SystemGlance.diskUsagePercent
                            fontFamily: root.textFontFamily
                        }

                        DiskRow {
                            label: "Home"
                            valueText: SystemGlance.homeDiskText || "0 / 0 GB"
                            percent: SystemGlance.homeDiskUsagePercent
                            fontFamily: root.textFontFamily
                        }
                    }
                }
            }
        }
    }
}
