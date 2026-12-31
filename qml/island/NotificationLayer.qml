import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import IslandBackend
import "../common/NotificationText.js" as NotificationText

Item {
    id: root

    readonly property var userConfig: UserConfig

    property bool showCondition: false
    property int notificationId: 0
    property string appName: ""
    property string appIcon: ""
    property string summary: ""
    property string body: ""
    property var actions: []
    property string imagePath: ""
    property int urgency: 1
    property string iconText: ""
    property bool expanded: false
    // The widest the popup may be on its screen.
    property real availableWidth: expandedMaximumWidth
    property var configSource: null
    readonly property var activeConfig: configSource || userConfig
    property string iconFontFamily: ShellFonts.iconFamily
    property string textFontFamily: activeConfig.textFontFamily
    property string heroFontFamily: activeConfig.heroFontFamily

    signal expansionToggleRequested()
    signal actionTriggered(string actionKey)
    signal closeRequested()
    signal dismissRequested()

    focus: true
    Keys.onEscapePressed: function(event) {
        root.closeRequested();
        event.accepted = true;
    }
    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape) {
            root.closeRequested();
            event.accepted = true;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (root.hasEffectiveActions) {
                event.accepted = true;
                // Enter held down opens the popup, and must not run an action there.
                if (event.isAutoRepeat)
                    return;
                if (root.expanded || root.actionsFit)
                    root.actionTriggered(root.effectiveActions[0].id);
                else
                    root.expansionToggleRequested();
            }
        }
    }

    // --- OTP Extraction & Feedback State ---
    property bool otpCopied: false

    Timer {
        id: otpFeedbackTimer
        interval: 2200
        repeat: false
        onTriggered: root.otpCopied = false
    }

    function extractOtp(title, text) {
        const combined = ((title || "") + " " + (text || "")).trim();
        if (!combined) return "";

        // Explicit pattern: "OTP: 123456", "code is 492019", "verification code 948-201", "PIN: 5821"
        const explicitMatch = combined.match(/(?:otp|code|pin|verification|passcode|token|password)[\s:=#\-]+([0-9]{4,8}|[0-9]{3}[-\s][0-9]{3})\b/i);
        if (explicitMatch && explicitMatch[1]) {
            return explicitMatch[1].replace(/[\s\-]/g, "");
        }

        // Contextual pattern: presence of verification keywords
        const hasContext = /\b(otp|code|verification|verify|pin|passcode|secret|token|auth|2fa|login|confirm|authenticate)\b/i.test(combined);
        if (hasContext) {
            const numbers = combined.match(/\b[0-9]{4,8}\b/g);
            if (numbers && numbers.length > 0) {
                // Prefer 6-digit code (industry standard TOTP/SMS)
                const sixDigit = numbers.find(n => n.length === 6);
                if (sixDigit) return sixDigit;
                const notYear = numbers.find(n => !n.startsWith("202") && !n.startsWith("19"));
                if (notYear) return notYear;
                return numbers[0];
            }
            const split = combined.match(/\b([0-9]{3})[-\s]([0-9]{3})\b/);
            if (split) return split[1] + split[2];
        }
        return "";
    }

    // Only the text people see: link targets and URLs are not scanned for codes.
    readonly property string extractedOtp: extractOtp(summary,
        NotificationText.linkLabels(body).replace(/https?:\/\/\S+/gi, " "))
    readonly property bool hasOtp: extractedOtp !== ""

    function copyOtpToClipboard() {
        if (!extractedOtp) return;
        SystemServices.copyToClipboard(extractedOtp);
        root.otpCopied = true;
        otpFeedbackTimer.restart();
    }

    // --- App, Agent & Avatar Detection ---
    readonly property bool isMessagingApp: {
        const lower = (appName || "").toLowerCase();
        const keywords = [
            "telegram", "discord", "slack", "whatsapp", "signal",
            "element", "thunderbird", "matrix", "kdeconnect", "messages",
            "sms", "wechat", "teams", "skype", "viber", "revolt", "cinny", "fluffychat"
        ];
        return keywords.some(k => lower.includes(k));
    }

    readonly property bool isAgentNotification: {
        const lowerApp = (appName || "").toLowerCase();
        const lowerSum = (summary || "").toLowerCase();
        const lowerBody = (body || "").toLowerCase();
        const agents = [
            "antigravity", "codex", "cursor", "opencode", "claude code",
            "claude", "copilot", "aider", "gemini", "codeium", "cody"
        ];
        return agents.some(a => lowerApp.includes(a) || lowerSum.includes(a))
            || lowerSum.includes("tool confirmation")
            || lowerSum.includes("permission request")
            || lowerSum.includes("allow tool")
            || lowerSum.includes("action required")
            || lowerBody.includes("tool confirmation")
            || lowerBody.includes("permission");
    }

    // Resolved sender avatar (photo/image file)
    readonly property string resolvedSenderAvatar: {
        if (imagePath !== "" && (imagePath.startsWith("/") || imagePath.startsWith("file://") || imagePath.startsWith("image://"))) {
            return imagePath;
        }
        if (appIcon !== "" && (appIcon.startsWith("/") || appIcon.startsWith("file://"))) {
            return appIcon;
        }
        return "";
    }
    readonly property bool hasSenderAvatar: resolvedSenderAvatar !== ""

    // Resolved official app icon (symbolic / theme icon)
    readonly property string resolvedAppIcon: {
        if (appIcon !== "" && !appIcon.startsWith("/") && !appIcon.startsWith("file://")) {
            const p = Quickshell.iconPath(appIcon, true);
            if (p !== "") return p;
        }
        if (appName !== "") {
            const p = Quickshell.iconPath(appName.toLowerCase(), true);
            if (p !== "") return p;
        }
        if (imagePath !== "" && !imagePath.startsWith("/") && !imagePath.startsWith("file://") && !imagePath.startsWith("image://")) {
            const p = Quickshell.iconPath(imagePath, true);
            if (p !== "") return p;
        }
        if (isAgentNotification) {
            const p = Quickshell.iconPath("terminal", true);
            if (p !== "") return p;
        }
        return "";
    }
    readonly property bool hasResolvedAppIcon: resolvedAppIcon !== ""
    readonly property bool hasImageAttachment: imagePath !== "" && (imagePath.startsWith("/") || imagePath.startsWith("file://") || imagePath.startsWith("image://")) && imagePath !== resolvedSenderAvatar

    // --- Actions Handling ---
    readonly property var filteredActions: {
        if (!actions || actions.length === 0) return [];
        const result = [];
        for (let i = 0; i < actions.length; i++) {
            const a = actions[i];
            if (NotificationText.isSettingsAction(a))
                continue;
            result.push(a);
        }
        return result;
    }

    readonly property bool hasActions: filteredActions.length > 0
    readonly property var effectiveActions: filteredActions
    readonly property bool hasEffectiveActions: effectiveActions.length > 0
    readonly property var actionLabels: effectiveActions.map(action => NotificationText.actionLabel(action))
    readonly property string choicesLabel: effectiveActions.length === 1 ? "1 choice" : effectiveActions.length + " choices"
    readonly property bool hasInlineActions: hasOtp || hasEffectiveActions

    // --- Content Texts & Sizing Probes ---
    readonly property string displayTitle: summary !== "" ? summary : (appName !== "" ? appName : "Notification")
    readonly property string displayBody: {
        if (body !== "" && body !== summary) return body;
        return "";
    }

    readonly property string displayBodyLine: NotificationText.oneLine(displayBody)
    readonly property string combinedPreviewText: {
        if (summary !== "" && displayBodyLine !== "") return summary + "  •  " + displayBodyLine;
        if (summary !== "") return summary;
        if (displayBodyLine !== "") return displayBodyLine;
        return "New notification";
    }

    readonly property real minimumWidth: 320
    readonly property real compactMaximumWidth: 520
    readonly property real expandedMaximumWidth: 540
    readonly property real maximumWidth: expanded ? expandedMaximumWidth : compactMaximumWidth

    readonly property real horizontalPadding: 14
    readonly property real compactVerticalPadding: 7
    readonly property real expandedVerticalPadding: 12

    readonly property bool hasOverflowContent: true

    // The collapsed row without its text and buttons: icon, chevron, the gaps and the padding.
    readonly property real compactChromeWidth: 36 + 18 + 3 * 11 + horizontalPadding * 2
    readonly property real compactMinimumTextWidth: 140

    function buttonWidth(label) {
        buttonMetrics.font; // a binding on advanceWidth() alone doesn't follow the font
        return Math.min(Math.ceil(buttonMetrics.advanceWidth(label)), 150) + 18;
    }

    // As wide as the wider of its two texts, so nothing moves when it says "Copied!".
    readonly property real codeButtonWidth: 19 + Math.max(buttonWidth("Copy " + extractedOtp), buttonWidth("Copied!"))

    function buttonRowWidth(labels) {
        const widths = labels.map(label => buttonWidth(label));
        if (hasOtp)
            widths.push(codeButtonWidth);
        return widths.reduce((sum, width) => sum + width, 6 * Math.max(0, widths.length - 1));
    }

    // Either all of the app's buttons show or none: one alone would look like the only choice.
    readonly property bool actionsFit: !hasEffectiveActions
        || compactChromeWidth + compactMinimumTextWidth + buttonRowWidth(actionLabels) <= Math.min(compactMaximumWidth, availableWidth)

    readonly property real compactPreferredWidth: {
        const textW = Math.ceil(Math.max(contentMetrics.advanceWidth, titleMetrics.advanceWidth));
        const buttonsW = buttonRowWidth(actionsFit ? actionLabels : [choicesLabel]);
        return Math.max(minimumWidth, Math.min(compactMaximumWidth, textW + compactChromeWidth + buttonsW));
    }

    readonly property real compactPreferredHeight: (hasInlineActions || displayBody !== "") ? 64 : 56
    readonly property real expandedPreferredWidth: expandedMaximumWidth
    readonly property real expandedContentWidth: Math.min(expandedMaximumWidth, availableWidth) - horizontalPadding * 2
    readonly property real expandedPreferredHeight: Math.max(
        130,
        Math.min(420, expandedColumn.implicitHeight + (hasEffectiveActions ? expandedActionBar.implicitHeight + 18 : 0) + 48 + expandedVerticalPadding * 2)
    )

    readonly property real preferredWidth: expanded ? expandedPreferredWidth : compactPreferredWidth
    readonly property real preferredHeight: expanded ? expandedPreferredHeight : compactPreferredHeight

    anchors.fill: parent
    anchors.margins: 0
    opacity: showCondition ? 1 : 0

    Behavior on opacity {
        NumberAnimation {
            duration: showCondition ? 160 : 80
            easing.type: Easing.InOutQuad
        }
    }

    TextMetrics {
        id: contentMetrics
        font.family: textFontFamily
        font.pixelSize: userConfig.bodyFontSize
        font.weight: Font.DemiBold
        font.letterSpacing: -0.15
        text: combinedPreviewText
    }

    TextMetrics {
        id: titleMetrics
        font.family: textFontFamily
        font.pixelSize: 13
        font.weight: Font.Bold
        font.letterSpacing: -0.1
        text: displayTitle
    }

    FontMetrics {
        id: buttonMetrics
        font.family: textFontFamily
        font.pixelSize: 11
        font.weight: Font.DemiBold
    }

    Text {
        textFormat: Text.PlainText
        id: compactContentProbe
        x: -10000
        y: -10000
        height: 0
        opacity: 0
        width: 260
        text: displayBodyLine !== "" ? displayBodyLine : displayTitle
        font.pixelSize: 12
        font.family: textFontFamily
        wrapMode: Text.WordWrap
    }

    // =========================================================================
    // COMPACT CAPSULE VIEW
    // =========================================================================
    Item {
        id: compactView
        anchors.fill: parent
        anchors.leftMargin: horizontalPadding
        anchors.rightMargin: horizontalPadding
        anchors.topMargin: compactVerticalPadding
        anchors.bottomMargin: compactVerticalPadding
        visible: !root.expanded

        RowLayout {
            anchors.fill: parent
            spacing: 11

            // --- Left: Avatar / App Icon Slot ---
            Item {
                Layout.preferredWidth: 36
                Layout.preferredHeight: 36
                Layout.alignment: Qt.AlignVCenter

                // Circular contact avatar
                Item {
                    anchors.centerIn: parent
                    width: 34
                    height: 34
                    visible: root.hasSenderAvatar

                    Rectangle {
                        id: compactAvatarMask
                        anchors.fill: parent
                        radius: 17
                        visible: false
                        layer.enabled: root.showCondition && root.hasSenderAvatar
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: 17
                        color: StyleTokens.cardFillActive
                    }

                    Image {
                        id: compactAvatarImg
                        anchors.fill: parent
                        source: root.resolvedSenderAvatar
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        mipmap: true
                        sourceSize: Qt.size(68, 68)
                        visible: status === Image.Ready
                        layer.enabled: root.showCondition && root.hasSenderAvatar && status === Image.Ready
                        layer.effect: OpacityMask {
                            maskSource: compactAvatarMask
                        }
                    }

                    Image {
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        sourceSize: Qt.size(40, 40)
                        visible: compactAvatarImg.status !== Image.Ready && root.hasResolvedAppIcon
                        source: root.resolvedAppIcon
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        smooth: true
                    }

                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        visible: compactAvatarImg.status !== Image.Ready && !root.hasResolvedAppIcon
                        text: root.iconText
                        color: StyleTokens.textSecondary
                        font.pixelSize: ShellFonts.icon(13)
                        font.family: root.iconFontFamily
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: 17
                        color: StyleTokens.transparent
                        border.color: StyleTokens.withAlpha(StyleTokens.textPrimary, 0.22)
                        border.width: 1
                    }
                }

                // Mini app badge overlay at bottom-right
                Rectangle {
                    width: 15
                    height: 15
                    radius: 7.5
                    x: 21
                    y: 21
                    color: StyleTokens.panel
                    border.color: StyleTokens.withAlpha(StyleTokens.textPrimary, 0.28)
                    border.width: 1
                    clip: true
                    visible: root.hasSenderAvatar && root.hasResolvedAppIcon

                    Image {
                        anchors.centerIn: parent
                        width: 11
                        height: 11
                        sourceSize: Qt.size(22, 22)
                        source: root.resolvedAppIcon
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        smooth: true
                    }
                }

                // Standard App Icon slot (when no avatar photo is present)
                Rectangle {
                    anchors.centerIn: parent
                    width: 34
                    height: 34
                    radius: 17
                    clip: true
                    visible: !root.hasSenderAvatar
                    color: root.isAgentNotification
                        ? StyleTokens.withAlpha(StyleTokens.accent, 0.22)
                        : (root.urgency === 2 ? StyleTokens.withAlpha(StyleTokens.danger, 0.2) : StyleTokens.cardFillActive)
                    border.color: root.isAgentNotification
                        ? StyleTokens.withAlpha(StyleTokens.accent, 0.5)
                        : (root.urgency === 2 ? StyleTokens.danger : StyleTokens.withAlpha(StyleTokens.textPrimary, 0.14))
                    border.width: 1

                    Image {
                        id: appIconImage
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        sourceSize: Qt.size(40, 40)
                        visible: root.hasResolvedAppIcon && status !== Image.Error
                        source: root.resolvedAppIcon
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        smooth: true
                        mipmap: true
                    }

                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        visible: !root.hasResolvedAppIcon || appIconImage.status === Image.Error
                        text: root.isAgentNotification ? "✦" : (root.urgency === 2 ? "" : root.iconText)
                        color: root.isAgentNotification
                            ? StyleTokens.accent
                            : (root.urgency === 2 ? StyleTokens.danger : StyleTokens.textPrimaryBright)
                        font.pixelSize: root.isAgentNotification ? 13 : ShellFonts.icon(13)
                        font.family: root.isAgentNotification ? root.textFontFamily : root.iconFontFamily
                    }
                }
            }

            // --- Center: Text Content Column ---
            Column {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 2
                clip: true

                Text {
                    textFormat: Text.PlainText
                    id: compactTitleText
                    width: parent.width
                    text: root.displayTitle
                    color: StyleTokens.textPrimaryBright
                    font.pixelSize: 13
                    font.family: root.textFontFamily
                    font.weight: Font.Bold
                    font.letterSpacing: -0.1
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    textFormat: Text.PlainText
                    id: compactBodyText
                    width: parent.width
                    visible: root.displayBody !== ""
                    text: root.displayBodyLine
                    color: StyleTokens.textSecondary
                    font.pixelSize: 11
                    font.family: root.textFontFamily
                    font.weight: Font.Normal
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            // --- Right: Smart Inline Action Pill (OTP or Actions) ---
            Item {
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: 30
                implicitWidth: actionRow.implicitWidth

                Row {
                    id: actionRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    // OTP Copy Pill Button
                    Rectangle {
                        id: otpCopyBtn
                        visible: root.hasOtp
                        height: 28
                        width: root.codeButtonWidth
                        radius: 14
                        color: root.otpCopied
                            ? StyleTokens.withAlpha(StyleTokens.success, 0.25)
                            : (otpMouse.pressed
                                ? StyleTokens.accentPressed
                                : (otpMouse.containsMouse ? StyleTokens.withAlpha(StyleTokens.accent, 0.28) : StyleTokens.withAlpha(StyleTokens.accent, 0.16)))
                        border.color: root.otpCopied
                            ? StyleTokens.success
                            : StyleTokens.withAlpha(StyleTokens.accent, 0.5)
                        border.width: 1

                        Row {
                            id: otpBtnLayout
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                textFormat: Text.PlainText
                                width: 14
                                horizontalAlignment: Text.AlignHCenter
                                text: root.otpCopied ? "✓" : "📋"
                                font.pixelSize: 11
                                font.family: root.textFontFamily
                                color: root.otpCopied ? StyleTokens.success : StyleTokens.accent
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Text {
                                textFormat: Text.PlainText
                                text: root.otpCopied ? "Copied!" : ("Copy " + root.extractedOtp)
                                font.pixelSize: 11
                                font.family: root.textFontFamily
                                font.weight: Font.DemiBold
                                color: root.otpCopied ? StyleTokens.success : StyleTokens.textPrimaryBright
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        MouseArea {
                            id: otpMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.copyOtpToClipboard();
                            }
                        }
                    }

                    Repeater {
                        model: root.actionsFit ? root.effectiveActions : []
                        delegate: NotificationActionButton {
                            label: NotificationText.actionLabel(modelData)
                            accented: modelData.id === "default"
                            textFontFamily: root.textFontFamily
                            onClicked: root.actionTriggered(modelData.id)
                        }
                    }

                    NotificationActionButton {
                        visible: !root.actionsFit
                        label: root.choicesLabel
                        textFontFamily: root.textFontFamily
                        onClicked: root.expansionToggleRequested()
                    }
                }
            }

            Item {
                visible: root.hasOverflowContent
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 18
                Layout.preferredHeight: 28

                Text {
                    anchors.centerIn: parent
                    text: "\u{F0140}"
                    textFormat: Text.PlainText
                    color: expandMouse.containsMouse ? StyleTokens.textPrimary : StyleTokens.textMuted
                    font.family: root.iconFontFamily
                    font.pixelSize: ShellFonts.icon(14)
                }

                MouseArea {
                    id: expandMouse
                    anchors.fill: parent
                    anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.expansionToggleRequested()
                }
            }
        }
    }

    // =========================================================================
    // EXPANDED RICH DETAILS VIEW
    // =========================================================================
    Item {
        id: expandedView
        anchors.fill: parent
        anchors.leftMargin: horizontalPadding
        anchors.rightMargin: horizontalPadding
        anchors.topMargin: expandedVerticalPadding
        anchors.bottomMargin: expandedVerticalPadding
        visible: root.expanded

        ColumnLayout {
            anchors.fill: parent
            spacing: 8

            // --- Header: App Name, Urgency / Source, Close Button ---
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                spacing: 8

                // Header icon (circular 24x24)
                Item {
                    Layout.preferredWidth: 24
                    Layout.preferredHeight: 24
                    Layout.alignment: Qt.AlignVCenter

                    Rectangle {
                        anchors.fill: parent
                        radius: 12
                        color: root.hasSenderAvatar
                            ? StyleTokens.cardFillActive
                            : (root.isAgentNotification
                                ? StyleTokens.withAlpha(StyleTokens.accent, 0.22)
                                : (root.urgency === 2 ? StyleTokens.withAlpha(StyleTokens.danger, 0.2) : StyleTokens.cardFillActive))
                        border.color: root.isAgentNotification
                            ? StyleTokens.withAlpha(StyleTokens.accent, 0.45)
                            : (root.urgency === 2 ? StyleTokens.danger : StyleTokens.withAlpha(StyleTokens.textPrimary, 0.15))
                        border.width: 1
                        Rectangle {
                            id: expandedAvatarMask
                            anchors.fill: parent
                            radius: 12
                            visible: false
                            layer.enabled: root.showCondition && root.hasSenderAvatar
                        }

                        Image {
                            anchors.fill: parent
                            visible: root.hasSenderAvatar && status === Image.Ready
                            source: root.resolvedSenderAvatar
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            smooth: true
                            mipmap: true
                            sourceSize: Qt.size(56, 56)
                            layer.enabled: root.showCondition && root.hasSenderAvatar && status === Image.Ready
                            layer.effect: OpacityMask {
                                maskSource: expandedAvatarMask
                            }
                        }

                        Image {
                            id: appIconHeaderImage
                            anchors.centerIn: parent
                            width: 16
                            height: 16
                            sourceSize: Qt.size(32, 32)
                            visible: !root.hasSenderAvatar && root.hasResolvedAppIcon && status !== Image.Error
                            source: root.resolvedAppIcon
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            smooth: true
                            mipmap: true
                        }

                        Text {
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            visible: !root.hasSenderAvatar && (!root.hasResolvedAppIcon || appIconHeaderImage.status === Image.Error)
                            text: root.isAgentNotification ? "✦" : (root.urgency === 2 ? "" : root.iconText)
                            color: root.isAgentNotification ? StyleTokens.accent : (root.urgency === 2 ? StyleTokens.danger : StyleTokens.textSecondary)
                            font.pixelSize: root.isAgentNotification ? 11 : ShellFonts.icon(11)
                            font.family: root.isAgentNotification ? root.textFontFamily : root.iconFontFamily
                        }
                    }
                }

                // App Title and Subtitle
                Column {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 0

                    Row {
                        spacing: 6
                        Text {
                            textFormat: Text.PlainText
                            text: root.appName !== "" ? root.appName : "Notification"
                            color: StyleTokens.textPrimaryBright
                            font.pixelSize: 12
                            font.family: root.textFontFamily
                            font.weight: Font.Bold
                        }

                        Text {
                            textFormat: Text.PlainText
                            text: "•"
                            color: StyleTokens.textMuted
                            font.family: root.textFontFamily
                            font.pixelSize: 10
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Text {
                            textFormat: Text.PlainText
                            text: root.isAgentNotification
                                ? "Agent Prompt"
                                : (root.isMessagingApp ? "Message" : (root.urgency === 2 ? "High Priority" : "Just now"))
                            color: root.isAgentNotification
                                ? StyleTokens.accent
                                : (root.urgency === 2 ? StyleTokens.danger : StyleTokens.textMuted)
                            font.pixelSize: 11
                            font.family: root.textFontFamily
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }

                Item {
                    Layout.preferredWidth: 18
                    Layout.preferredHeight: 28
                    Layout.alignment: Qt.AlignVCenter

                    Text {
                        anchors.centerIn: parent
                        text: "\u{F0143}"
                        textFormat: Text.PlainText
                        color: collapseMouse.containsMouse ? StyleTokens.textPrimary : StyleTokens.textMuted
                        font.family: root.iconFontFamily
                        font.pixelSize: ShellFonts.icon(14)
                    }

                    MouseArea {
                        id: collapseMouse
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.expansionToggleRequested()
                    }
                }
            }

            // Divider Line
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: StyleTokens.withAlpha(StyleTokens.textPrimary, 0.08)
            }

            // --- Scrollable Body Content ---
            Flickable {
                id: expandedFlickable
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: width
                contentHeight: expandedColumn.implicitHeight
                interactive: contentHeight > height

                Column {
                    id: expandedColumn
                    width: expandedFlickable.width
                    spacing: 8

                    // Title / Summary
                    Text {
                        textFormat: Text.PlainText
                        id: expandedSummaryText
                        width: parent.width
                        text: root.displayTitle
                        color: StyleTokens.textPrimaryBright
                        font.pixelSize: 14
                        font.family: root.textFontFamily
                        font.weight: Font.Bold
                        font.letterSpacing: -0.1
                        wrapMode: Text.WordWrap
                    }

                    // Full Body
                    Text {
                        id: expandedBodyText
                        visible: root.displayBody !== ""
                        width: parent.width
                        // Line breaks kept; http(s) links clickable, opened scoped.
                        text: NotificationText.toStyledText(root.displayBody)
                        textFormat: Text.StyledText
                        linkColor: StyleTokens.accent
                        onLinkActivated: function(link) {
                            if (/^https?:\/\//i.test(link))
                                SystemServices.launchDetached(["xdg-open", link]);
                        }
                        color: StyleTokens.textSecondary
                        font.pixelSize: 12
                        font.family: root.textFontFamily
                        font.weight: Font.Normal
                        lineHeight: 1.2
                        wrapMode: Text.WordWrap
                    }

                    // --- Dedicated OTP Banner Card ---
                    Rectangle {
                        visible: root.hasOtp
                        width: parent.width
                        height: 52
                        radius: 10
                        color: root.otpCopied ? StyleTokens.withAlpha(StyleTokens.success, 0.16) : StyleTokens.withAlpha(StyleTokens.accent, 0.12)
                        border.color: root.otpCopied ? StyleTokens.success : StyleTokens.withAlpha(StyleTokens.accent, 0.4)
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 12
                            spacing: 12

                            Column {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 1

                                Text {
                                    textFormat: Text.PlainText
                                    text: root.extractedOtp
                                    color: StyleTokens.textPrimaryBright
                                    font.pixelSize: 17
                                    font.family: root.heroFontFamily || root.textFontFamily
                                    font.weight: Font.Bold
                                    font.letterSpacing: 2
                                }

                                Text {
                                    textFormat: Text.PlainText
                                    text: root.otpCopied ? "✓ Copied to clipboard!" : "Verification code detected"
                                    color: root.otpCopied ? StyleTokens.success : StyleTokens.textMuted
                                    font.pixelSize: 11
                                    font.family: root.textFontFamily
                                }
                            }

                            Rectangle {
                                Layout.preferredHeight: 28
                                Layout.preferredWidth: otpCardBtnText.implicitWidth + 20
                                radius: 14
                                color: root.otpCopied
                                    ? StyleTokens.success
                                    : (otpCardMouse.containsMouse ? StyleTokens.accent : StyleTokens.accentSoft)
                                border.color: root.otpCopied ? StyleTokens.success : StyleTokens.withAlpha(StyleTokens.accent, 0.6)
                                border.width: 1

                                Text {
                                    textFormat: Text.PlainText
                                    id: otpCardBtnText
                                    anchors.centerIn: parent
                                    text: root.otpCopied ? "Copied" : "Copy Code"
                                    color: root.otpCopied ? StyleTokens.textPrimaryBright : StyleTokens.textOnAccent
                                    font.pixelSize: 11
                                    font.family: root.textFontFamily
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    id: otpCardMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.copyOtpToClipboard()
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            z: -1
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.copyOtpToClipboard()
                        }
                    }

                    // --- Image Attachment Preview ---
                    Rectangle {
                        visible: root.hasImageAttachment && imageAttachment.status !== Image.Error
                        width: Math.min(parent.width, 220)
                        height: visible ? 100 : 0
                        radius: 8
                        color: StyleTokens.clearBlack
                        clip: true

                        Image {
                            id: imageAttachment
                            anchors.fill: parent
                            source: root.imagePath
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize: Qt.size(440, 200)
                        }
                    }
                }
            }

            // --- Bottom Action Bar ---
            Flow {
                id: expandedActionBar
                Layout.fillWidth: true
                // The open popup's own width, so the rows don't change while it opens.
                Layout.minimumWidth: root.expandedContentWidth
                spacing: 8
                visible: root.hasEffectiveActions

                Repeater {
                    model: root.effectiveActions
                    delegate: NotificationActionButton {
                        height: 30
                        label: NotificationText.actionLabel(modelData)
                        accented: modelData.id === "default"
                        maximumLabelWidth: expandedActionBar.width - 18
                        textFontFamily: root.textFontFamily
                        onClicked: root.actionTriggered(modelData.id)
                    }
                }

                NotificationActionButton {
                    height: 30
                    label: "Dismiss"
                    textFontFamily: root.textFontFamily
                    onClicked: root.dismissRequested()
                }
            }
        }
    }
}
