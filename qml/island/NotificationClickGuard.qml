import QtQuick

// Lies on top of content that moves under the pointer and takes the clicks meant for what was there before.
MouseArea {
    id: root

    signal clickedAgain()

    // The island's own: one in here would keep the hover from what is below.
    property HoverHandler hoverTracker: null
    // The pointer has stayed at restPoint since a click opened or closed something.
    property bool resting: false
    property point restPoint
    property real restWindowHeight: 0
    property bool again: false
    property bool byFinger: false

    function moved() {
        settle.restart();
    }

    // Until the pointer moves or scrolls, a further click is for the same thing.
    function toggled() {
        moved();
        // A finger does not rest on what it tapped, yet its tap counts as hover for a moment.
        resting = !byFinger && !!hoverTracker && hoverTracker.hovered;
        if (resting) {
            restPoint = hoverTracker.point.scenePosition;
            restWindowHeight = Window.height;
        }
    }

    function atRestPoint(point) {
        const dy = point.y - restPoint.y;
        // At the bottom edge the window grows upwards, so a pointer at rest has a new y in it.
        const grown = Window.height - restWindowHeight;
        // Less than startDragDistance: in the popup the x is within 10 px of the arrow on a narrow screen.
        return Math.hypot(point.x - restPoint.x, Math.min(Math.abs(dy), Math.abs(dy - grown))) <= 4;
    }

    onPressed: (mouse) => {
        byFinger = mouse.source !== Qt.MouseEventNotSynthesized;
        again = !settle.running && resting && atRestPoint(mapToItem(null, mouse.x, mouse.y));
        mouse.accepted = settle.running || again;
    }
    onClicked: (mouse) => {
        // Not for a drag that started at rest.
        if (!again || !atRestPoint(mapToItem(null, mouse.x, mouse.y)))
            return;
        // A toggle sets it again; without one the next click is for what is there.
        resting = false;
        clickedAgain();
    }

    onWheel: (wheel) => {
        resting = false;
        wheel.accepted = false;
    }

    Timer {
        id: settle
        interval: 400
    }

    Connections {
        target: root.hoverTracker
        function onPointChanged() {
            if (!root.atRestPoint(root.hoverTracker.point.scenePosition))
                root.resting = false;
        }
    }
}
