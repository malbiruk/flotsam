import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "qml/common"
import "qml/common/NotificationText.js" as NotificationText

// Run by island_remap_tests.py: the real island on every screen, asked for displays over IPC ("remap").
ShellRoot {
    id: test
    property bool animate: false
    property int nextId: 100
    // The container whose openState is logged: set by the first notify.
    property var watched: null

    function log(what) {
        console.info("REMAP_TEST " + Date.now() + " " + what);
    }

    function find(item, pred) {
        if (!item)
            return null;
        if (pred(item))
            return item;
        for (const child of item.children) {
            const found = find(child, pred);
            if (found)
                return found;
        }
        return null;
    }

    function island() {
        return islands.instances[0];
    }

    function container(island) {
        return find(island.contentItem, item => item.islandState !== undefined && item.drawnBeyondRest !== undefined);
    }

    function systemState(island) {
        return find(island.contentItem, item => item.lyricsCavaActive !== undefined);
    }

    NotificationLog {
        id: sharedLog
    }

    IslandTimer {
        id: sharedTimer
    }

    Variants {
        id: islands
        model: Quickshell.screens

        DynamicIslandWindow {
            required property var modelData
            screen: modelData
            shellRootController: controller
            notificationLog: sharedLog
            islandTimer: sharedTimer
        }
    }

    Connections {
        target: test.watched
        function onOpenStateChanged() { test.log("open " + test.watched.openState); }
    }

    // Stand-in for shell.qml's notification daemon.
    QtObject {
        id: controller
        function invokeNotificationAction(id, actionKey, window) { return true; }
        function notificationIsResident(id) { return false; }
        function dismissNotification(id) {
            for (const island of islands.instances)
                island.removeNotification(id);
        }
    }

    // Stand-in for cava: new levels every 16 ms while the visualizer shows, so the island draws all the time.
    Timer {
        interval: 16
        repeat: true
        running: test.animate
        onTriggered: {
            for (const island of islands.instances) {
                const state = test.systemState(island);
                if (state && state.lyricsCavaActive)
                    state.cavaLevels = [Math.random(), Math.random(), Math.random(), Math.random(), Math.random()];
            }
        }
    }

    IpcHandler {
        target: "remap"

        function volume(): void {
            test.log("volume");
            test.container(test.island()).showTransientCapsule("\ueb75", 0.5);
        }
        function notify(timeoutMs: int): void {
            test.nextId++;
            test.log("notify " + test.nextId);
            test.island().presentNotificationRecord(NotificationText.normalizeNotification(
                { id: test.nextId, appName: "Harbour", summary: "Ferry at the pier", body: "Boarding in five minutes",
                  expireTimeoutMs: timeoutMs, actions: [{ id: "default", text: "" }] }), "popup");
            test.watched = test.container(test.island());
            test.log("armed " + test.watched.autoHideTimerStartedAt);
        }
        function controlCenter(): void {
            test.log("controlCenter");
            test.island().toggleControlCenterWindow();
        }
        function setAnimate(on: bool): void {
            test.log("animate " + on);
            test.animate = on;
        }
        function state(): string {
            const island = test.island();
            return JSON.stringify({
                state: test.container(island).islandState,
                layer: island.WlrLayershell.layer,
                autoHide: island.autoHideProgress,
                cava: test.systemState(island).lyricsCavaActive
            });
        }
    }
}
