import QtQuick
import IslandBackend

Item {
    id: root

    visible: false
    width: 0
    height: 0

    property string currentTime: "00:00"
    // currentTime, with seconds while showSeconds is on.
    property string islandTime: "00:00"
    property string currentDateLabel: "Mon, Jan 01"
    property string clockFormat: "24"
    property bool showSeconds: false
    // Out of sight the clock ticks once a minute, whatever showSeconds says.
    property bool inSight: true

    readonly property var monthNames: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    readonly property var dayNames: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    function padTwoDigits(value) {
        return value < 10 ? "0" + value : String(value);
    }

    function formatDateLabel(now) {
        return dayNames[now.getDay()]
            + ", "
            + monthNames[now.getMonth()]
            + " "
            + padTwoDigits(now.getDate());
    }

    function updateClock() {
        const now = new Date();
        const timeWith = seconds => Qt.formatTime(now, root.clockFormat === "24" ? "HH:mm" + seconds : "hh:mm" + seconds + " ap");
        root.currentTime = timeWith("");
        root.islandTime = timeWith(root.showSeconds ? ":ss" : "");
        root.currentDateLabel = root.formatDateLabel(now);
        const nextTick = root.showSeconds && root.inSight ? 1 : 60 - now.getSeconds();
        clockTimer.interval = nextTick * 1000 - now.getMilliseconds();
    }

    onClockFormatChanged: updateClock()
    onShowSecondsChanged: updateClock()
    onInSightChanged: {
        if (showSeconds)
            updateClock();
    }

    // The timer stands still during sleep.
    Connections {
        target: SystemServices

        function onWokeUp() {
            root.updateClock();
        }
    }

    Timer {
        id: clockTimer

        running: true
        repeat: true
        triggeredOnStart: true
        interval: 1000

        onTriggered: root.updateClock()
    }
}
