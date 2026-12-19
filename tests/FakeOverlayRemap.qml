import QtQuick
import "auto_hide_states.js" as Registry

// Stands in for OverlayRemap in auto_hide_states.qml, which sets remapping.
QtObject {
    property var window
    property var item
    property bool overlay
    property bool remapping: false

    Component.onCompleted: Registry.remaps.push(this)
}
