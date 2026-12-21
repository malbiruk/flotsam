import QtQuick
import QtQuick.Controls
import FlotsamSettings 1.0

// A font picked from a list that typing filters: flotsam's own, the system's, or an installed one.
SettingRow {
    id: row

    readonly property string stored: UserConfig[keyName]
    readonly property string shipped: backend.shippedTextFamily
    readonly property string flotsamLabel: "flotsam's font (" + shipped + ")"
    readonly property bool notInstalled: !same(stored, shipped) && !backend.fontInstalled(stored)
    readonly property string label: same(stored, shipped) ? flotsamLabel
                                  : same(stored, "Sans Serif") ? "System font"
                                  : notInstalled ? stored + " (not installed)" : stored
    readonly property var entries: (notInstalled ? [{ label: label, family: stored }] : []).concat(
        [{ label: flotsamLabel, family: shipped }, { label: "System font", family: "Sans Serif" }],
        backend.installedFontFamilies.filter(family => !same(family, shipped)).map(family => ({ label: family, family: family })))
    property string query: ""
    readonly property var shown: entries.filter(entry => entry.label.toLowerCase().includes(query.toLowerCase()))
    // Scrolling it closes the list.
    property Item page: null

    function same(a, b) {
        return a.toLowerCase() === b.toLowerCase()
    }

    function showLabel() {
        field.text = label
        if (field.activeFocus)
            field.selectAll() // So a paste or an input method replaces it too.
    }

    function openList() {
        for (let item = parent; item && !page; item = item.parent) {
            if (item.contentY !== undefined)
                page = item
        }
        const top = box.mapToItem(null, 0, 0).y
        const below = box.Window.height - top - box.height
        popup.above = below < 8 * 32 + 20 && top > below
        popup.room = (popup.above ? top : below) - 4 - popup.margins
        list.pointer = null
        popup.open()
        highlight()
    }

    // The entry named as typed, else the first one listed; with nothing typed, the current one.
    function highlight() {
        const typed = query.toLowerCase()
        const named = shown.findIndex(entry => entry.label.toLowerCase() === typed || entry.family.toLowerCase() === typed)
        moveTo(typed === "" ? shown.findIndex(entry => same(entry.family, stored))
                            : named >= 0 ? named : shown.length > 0 ? 0 : -1)
    }

    function moveTo(index) {
        list.currentIndex = index
        if (index >= 0)
            list.positionViewAtIndex(index, ListView.Contain)
    }

    function pick(family) {
        popup.close()
        if (!same(family, stored))
            ConfigStore.writeText(keyName, same(family, shipped) ? "" : family)
    }

    onLabelChanged: {
        if (!popup.visible)
            showLabel()
    }
    Component.onCompleted: showLabel()

    Rectangle {
        id: box

        // What the island reads; the field shows its label.
        readonly property string savedText: row.stored

        width: 230
        height: 36
        radius: 6
        color: field.activeFocus ? Theme.cardBgColor
                                 : hover.hovered ? Theme.inputHoverBgColor
                                                 : Theme.inputBgColor
        border.width: 1
        border.color: field.activeFocus ? Theme.focusBorderColor
                                        : hover.hovered ? Theme.inputHoverBorderColor
                                                        : Theme.inputBorderColor

        Behavior on color { ColorAnimation { duration: Theme.animationDuration } }
        Behavior on border.color { ColorAnimation { duration: Theme.animationDuration } }

        FocusRing { shown: field.activeFocus }

        HoverHandler {
            id: hover
            cursorShape: Qt.IBeamCursor
        }

        TextField {
            id: field

            anchors.fill: parent
            background: null
            color: Theme.textColor
            selectionColor: Theme.selectedColor
            selectedTextColor: Theme.buttonTextColor
            font.family: Theme.textFontFamily
            font.pixelSize: 15
            leftPadding: 10
            rightPadding: 30
            verticalAlignment: TextInput.AlignVCenter
            autoScroll: activeFocus // A long label shows its start.
            Accessible.name: row.title

            onReleased: event => {
                const middle = event.button === Qt.MiddleButton
                if (middle && text === row.label) {
                    text = "" // Qt pastes the selection at the cursor next.
                    row.query = ""
                }
                if (popup.visible || !(middle || event.button === Qt.LeftButton))
                    return
                row.openList()
                if (!middle)
                    Qt.callLater(field.selectAll) // The click moves the cursor after this.
            }
            onTextEdited: {
                if (!popup.visible)
                    row.openList()
                row.query = text.trim()
                row.highlight()
            }
            onActiveFocusChanged: {
                if (!activeFocus)
                    popup.close()
                else if (focusReason !== Qt.MouseFocusReason)
                    selectAll() // Not on a click: its release would put the label in the primary selection.
            }

            Keys.onPressed: event => {
                const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                const step = event.key === Qt.Key_Down ? 1 : event.key === Qt.Key_Up ? -1 : 0
                if (!popup.visible) {
                    if (enter || step !== 0) {
                        row.openList()
                        selectAll()
                        event.accepted = true
                    } else if (event.key === Qt.Key_Backspace || event.matches(StandardKey.Paste)
                               || (event.text >= " " && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier)))) {
                        selectAll() // The key replaces the label, and the edit opens the list.
                    }
                    return
                }
                if (step !== 0) {
                    if (row.shown.length > 0)
                        row.moveTo(Math.max(0, Math.min(row.shown.length - 1, list.currentIndex + step)))
                } else if (enter) {
                    if (list.currentIndex >= 0)
                        row.pick(row.shown[list.currentIndex].family)
                    else if (text.trim() !== "")
                        row.pick(text.trim())
                    else
                        popup.close()
                } else if (event.key === Qt.Key_Escape) {
                    popup.close()
                }
                event.accepted = step !== 0 || enter || event.key === Qt.Key_Escape
            }
        }

        Item {
            anchors.right: parent.right
            anchors.rightMargin: 13
            anchors.verticalCenter: parent.verticalCenter
            width: 10
            height: 5

            Repeater {
                model: [45, -45]

                Rectangle {
                    required property int index
                    required property int modelData

                    x: index * 5 - 1
                    y: 1.75
                    width: 7
                    height: 1.5
                    radius: 0.75
                    rotation: modelData
                    antialiasing: true
                    color: Theme.subtleTextColor
                }
            }
        }

        Popup {
            id: popup

            property bool above: false
            property real room: 0

            y: above ? -height - 4 : box.height + 4
            width: box.width
            height: Math.min((list.count > 0 ? list.contentHeight : empty.height + 16) + topPadding + bottomPadding,
                             8 * 32 + topPadding + bottomPadding, room)
            margins: 8
            padding: 4
            closePolicy: Popup.CloseOnPressOutsideParent
            onClosed: {
                row.query = ""
                row.showLabel()
            }

            background: Rectangle {
                radius: 8
                color: Theme.cardBgColor
                border.width: 1
                border.color: Theme.cardBorderColor
            }

            contentItem: ListView {
                id: list

                property var pointer: null

                clip: true
                model: row.shown
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { }

                delegate: Rectangle {
                    id: entry

                    required property var modelData
                    required property int index
                    readonly property bool marked: row.same(modelData.family, row.stored)

                    width: ListView.view.width
                    height: 32
                    radius: 5
                    color: ListView.isCurrentItem ? Theme.accentSoftColor : "transparent"

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.right: check.left
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: entry.modelData.label
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.textColor
                        font.family: Theme.textFontFamily
                        font.pixelSize: 14
                    }

                    Text {
                        id: check

                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        visible: entry.marked
                        text: "✓"
                        color: Theme.accentColor
                        font.family: Theme.textFontFamily
                        font.pixelSize: 14
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onPositionChanged: mouse => {
                            // Only when the mouse moved, not when the list opened or scrolled under it.
                            const at = mapToItem(null, mouse.x, mouse.y)
                            const moved = list.pointer !== null && (at.x !== list.pointer.x || at.y !== list.pointer.y)
                            list.pointer = at
                            if (moved)
                                list.currentIndex = entry.index
                        }
                        onClicked: row.pick(entry.modelData.family)
                    }
                }

                Text {
                    id: empty

                    x: 8
                    y: 8
                    width: list.width - 16
                    visible: list.count === 0
                    text: "No installed font matches. Enter uses the name as typed."
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.subtleTextColor
                    font.family: Theme.textFontFamily
                    font.pixelSize: 13
                }
            }
        }
    }

    Connections {
        target: popup.visible ? row.page : null

        function onContentYChanged() {
            popup.close()
        }
    }
}
