import QtQuick

// The countdown the user sets: one for every island, and it goes on while there is none.
Timer {
    property int selectedHours: 0
    property int selectedMinutes: 5
    property int totalSeconds: 300
    property int remainingSeconds: 0
    // Started and not over; `running` is false while it is paused.
    property bool active: false
    // Wall-clock, so the countdown keeps going while the machine sleeps (Timer's clock is monotonic).
    property real deadlineMs: 0

    signal finished()
    // Reset, or given a new duration.
    signal wasReset()

    interval: 250
    repeat: true

    onRunningChanged: {
        if (running)
            deadlineMs = Date.now() + remainingSeconds * 1000;
    }
    onTriggered: {
        const nextRemainingSeconds = Math.max(0, Math.ceil((deadlineMs - Date.now()) / 1000));
        if (nextRemainingSeconds <= 0) {
            clear();
            finished();
        } else {
            remainingSeconds = nextRemainingSeconds;
        }
    }

    function clear() {
        remainingSeconds = 0;
        running = false;
        active = false;
    }

    function clampInput(value, minValue, maxValue) {
        const parsed = parseInt(value, 10);
        if (isNaN(parsed)) return minValue;
        return Math.max(minValue, Math.min(maxValue, parsed));
    }

    function sync(hours, minutes) {
        selectedHours = clampInput(hours, 0, 23);
        selectedMinutes = clampInput(minutes, 0, 59);
        totalSeconds = selectedHours * 3600 + selectedMinutes * 60;
        reset();
    }

    function toggle(hours, minutes) {
        if (running) {
            running = false;
            return;
        }

        if (!active || remainingSeconds <= 0) {
            sync(hours, minutes);
            remainingSeconds = totalSeconds;
            active = remainingSeconds > 0;
        }

        if (remainingSeconds > 0)
            running = true;
    }

    function reset() {
        clear();
        wasReset();
    }
}
