import QtQuick
import Quickshell.Widgets
import IslandBackend

// The resting island: [cover - lyric/title - cava] [clock] [bell, battery]. The clock is kept at the
// island's anchor (the capsule's centre plus `centerShift`); the music section grows to its
// left and the battery section to its right, so the capsule is asymmetric. Section widths are
// exposed for the capsule geometry and stay valid while the layer is hidden.
Item {
    id: root

    property string timeText: ""
    property bool showSeconds: false
    property string timeFontFamily: ""
    property string textFontFamily: ""
    property string iconFontFamily: ""
    property int textPixelSize: 14
    property real minimumCenterWidth: 80
    // Horizontal offset of the clock centre from the capsule centre (animated by the capsule).
    property real centerShift: 0

    property bool musicVisible: false
    property string musicText: ""
    property string artUrl: ""
    property var cavaLevels: []

    property bool batteryVisible: false
    property int batteryCapacity: 0
    property bool batteryCharging: false

    property bool unreadVisible: false
    property bool doNotDisturb: false
    readonly property bool bellVisible: unreadVisible || doNotDisturb

    property bool showCondition: true
    // False: shown and hidden at once.
    property bool fades: true
    // Room from the output's left margin to the clock's centre: the music section never grows
    // the capsule past it.
    property real roomLeftOfClock: Infinity

    readonly property real edgePadding: 12
    readonly property real innerSpacing: 8
    readonly property real coverSize: 20
    // Up to 480 px, within that room (at least 1 px: MarqueeText takes 0 as no cap).
    readonly property real musicTextMaxWidth: Math.max(1, Math.min(480, roomLeftOfClock - centerSectionWidth / 2
        - edgePadding - coverSize - innerSpacing * 2 - cavaBars.implicitWidth))
    readonly property real bellWidth: 22

    // With seconds, the time keeps its width and its characters their places. So kerning is off
    // (some fonts pull "11" together), and in a font whose digits differ in width even with "tnum"
    // each digit gets a cell as wide as the widest.
    readonly property var digitWidths: {
        digitMetrics.font; // advanceWidth() doesn't make the binding depend on it.
        return Array.from("0123456789", digit => digitMetrics.advanceWidth(digit));
    }
    readonly property real widestDigit: Math.max(...digitWidths)
    readonly property bool digitCells: showSeconds && Math.min(...digitWidths) < widestDigit

    readonly property real centerSectionWidth: Math.max(minimumCenterWidth, Math.ceil(timeMetrics.advanceWidth) + edgePadding * 2)
    readonly property real musicContentWidth: coverSize + innerSpacing + musicTitle.width + innerSpacing + cavaBars.implicitWidth
    readonly property real leftSectionWidth: musicVisible ? edgePadding + musicContentWidth : 0
    readonly property real widestLeftSectionWidth: edgePadding + coverSize + innerSpacing * 2 + musicTextMaxWidth + cavaBars.implicitWidth
    readonly property real bellSlotWidth: bellVisible ? bellWidth + (batteryVisible ? innerSpacing : 0) : 0
    readonly property real rightContentWidth: bellSlotWidth + (batteryVisible ? battery.implicitWidth : 0)
    readonly property real rightSectionWidth: rightContentWidth > 0 ? rightContentWidth + edgePadding : 0

    readonly property real centerX: width / 2 + centerShift - centerSectionWidth / 2
    readonly property real batteryCenterX: battery.x + battery.width / 2
    // The title's room in the music section as the capsule currently draws it (centerX follows
    // the capsule's animated width), so the row moves with the capsule's edge.
    readonly property real musicTitleSlotWidth: Math.max(0,
        centerX - edgePadding - coverSize - innerSpacing * 2 - cavaBars.implicitWidth)

    // The section under (x, y) in this item: "music", "bell", "battery", or "clock" for the
    // clock and any other capsule area.
    function sectionAt(x, y) {
        const rightStart = centerX + centerSectionWidth;
        if (x >= rightStart) {
            if (bellVisible && (!batteryVisible || x < rightStart + bellWidth + innerSpacing / 2))
                return "bell";
            return batteryVisible ? "battery" : "clock";
        }
        return musicVisible && x < centerX ? "music" : "clock";
    }

    anchors.fill: parent
    opacity: showCondition ? 1 : 0
    visible: opacity > 0.01

    // With fades false, ends a running fade: the write goes through the disabled Behavior.
    function cutFade() {
        opacity = Qt.binding(() => showCondition ? 1 : 0);
    }

    Behavior on opacity {
        enabled: root.fades
        NumberAnimation {
            duration: 110
            easing.type: Easing.InOutQuad
        }
    }

    TextMetrics {
        id: timeMetrics
        font.family: root.timeFontFamily
        font.pixelSize: root.textPixelSize + 1
        font.weight: Font.Bold
        font.letterSpacing: -0.25
        font.features: ({ "tnum": 1 })
        font.kerning: !root.showSeconds
        text: root.digitCells ? root.timeText.replace(/\d/g, root.digitWidths.indexOf(root.widestDigit)) : root.timeText
    }

    FontMetrics {
        id: digitMetrics
        font: timeMetrics.font
    }

    Row {
        id: musicRow
        x: root.centerX - width
        anchors.verticalCenter: parent.verticalCenter
        spacing: root.innerSpacing
        opacity: root.musicVisible ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: 130
                easing.type: Easing.InOutQuad
            }
        }

        ClippingRectangle {
            width: root.coverSize
            height: root.coverSize
            radius: 5
            color: StyleTokens.track
            anchors.verticalCenter: parent.verticalCenter

            Text {
                anchors.centerIn: parent
                visible: cover.status !== Image.Ready
                text: "\uf001"
                textFormat: Text.PlainText
                color: StyleTokens.textMuted
                font.family: root.iconFontFamily
                font.pixelSize: ShellFonts.icon(10)
            }

            Image {
                id: cover
                anchors.fill: parent
                source: root.artUrl
                visible: status === Image.Ready
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(root.coverSize * 2, root.coverSize * 2)
                asynchronous: true
                smooth: true
            }
        }

        Item {
            width: root.musicTitleSlotWidth
            height: musicTitle.height
            anchors.verticalCenter: parent.verticalCenter
            clip: true

            MarqueeText {
                id: musicTitle
                anchors.verticalCenter: parent.verticalCenter
                text: root.musicText
                pixelSize: root.textPixelSize
                fontFamily: root.textFontFamily
                fontWeight: Font.DemiBold
                letterSpacing: -0.15
                maxWidth: root.musicTextMaxWidth
                // Fits each line up to the cap; the capsule animates the width as lyric lines change.
                fixedWidth: false
                active: root.musicVisible && root.showCondition
            }
        }

        SwipeCavaBars {
            id: cavaBars
            anchors.verticalCenter: parent.verticalCenter
            levels: root.cavaLevels
            barCount: 5
            barWidth: 3
            barSpacing: 3
            minimumBarHeight: 4
        }
    }

    component TimeText: Text {
        objectName: "time"
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        color: StyleTokens.textPrimary
        horizontalAlignment: Text.AlignHCenter
        font: timeMetrics.font
    }

    TimeText {
        x: root.centerX
        width: root.centerSectionWidth
        text: root.timeText
        visible: !root.digitCells
    }

    Row {
        x: root.centerX + (root.centerSectionWidth - width) / 2
        anchors.verticalCenter: parent.verticalCenter

        Repeater {
            model: root.digitCells ? root.timeText.length : 0

            TimeText {
                required property int index
                text: root.timeText.charAt(index)
                width: text >= "0" && text <= "9" ? root.widestDigit : implicitWidth
            }
        }
    }

    Item {
        id: unreadBell
        x: root.centerX + root.centerSectionWidth
        anchors.verticalCenter: parent.verticalCenter
        width: root.bellWidth
        height: 20
        opacity: root.bellVisible ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: 130
                easing.type: Easing.InOutQuad
            }
        }

        Text {
            objectName: "bellIcon"
            anchors.centerIn: parent
            text: root.doNotDisturb ? "\u{F009B}" : "\uf0f3"
            textFormat: Text.PlainText
            color: StyleTokens.textPrimary
            font.family: root.iconFontFamily
            font.pixelSize: ShellFonts.icon(14)
        }

        Rectangle {
            objectName: "unreadDot"
            visible: root.unreadVisible
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 1
            anchors.rightMargin: 2
            width: 6
            height: 6
            radius: 3
            color: StyleTokens.accent
        }
    }

    BatteryIndicator {
        id: battery
        x: root.centerX + root.centerSectionWidth + root.bellSlotWidth
        anchors.verticalCenter: parent.verticalCenter
        capacity: root.batteryCapacity
        charging: root.batteryCharging
        iconFontFamily: root.iconFontFamily
        textFontFamily: root.textFontFamily
        opacity: root.batteryVisible ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: 130
                easing.type: Easing.InOutQuad
            }
        }
    }
}
