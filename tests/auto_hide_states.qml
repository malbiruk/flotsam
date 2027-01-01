import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Wayland
import IslandBackend
import "qml/common"
import "qml/common/NotificationText.js" as NotificationText
import "auto_hide_states.js" as Registry

// Run by auto_hide_states_tests.py with islandAutoHideDelayMs 300.
ShellRoot {
    id: test
    readonly property string scenario: Quickshell.env("AUTOHIDE_CASE")
    property int checks: 0
    property int zoneAtStart: -1
    property real progressAtStart: -1
    property int progressChanges: 0
    property int step: 0
    property bool failed: false
    // leftOfClock() at an earlier step, and the widest music section drawn in the current track.
    property real areaLeft: 0
    property real widestLine: 0
    // Changes of the island's layer, and autoHideProgress at the last one to Top.
    property int layerChanges: 0
    property real topProgress: -1
    // layerChanges and the capsule's width at an earlier step.
    property int changesBefore: 0
    property real widthBefore: 0
    // A reveal armed to come during the next slide-out, and whether it did.
    property bool revealArmed: false
    property bool revealedDuringSlideOut: false
    // A volume display armed to come as the next slide-out ends, and whether it did.
    property bool volumeArmed: false
    property bool volumeCame: false
    // A jump check armed for the middle of the next slide-in, and how many ran.
    property bool midSlideArmed: false
    property int midSlideChecks: 0
    // The capsule's x at an earlier step.
    property real xBefore: 0
    // The morph or fade being timed, and the capsule whose changes time it.
    property var morph: null
    property var fade: null
    property var tracked: null
    // From record() on: each islandState and dictationMode change with its wall-clock time, each value of
    // the reserved space, whether a slide-out began, and the lowest auto-hide progress.
    property var recording: null
    property real notifiedAt: 0
    property real volumeAt: 0
    property int mark: 0
    // The rows the list dropped by itself.
    property var droppedRows: []
    property int timerFinishes: 0

    function watch() {
        return Registry.watches[0];
    }

    function remap() {
        return Registry.remaps[0];
    }

    function shown() {
        return island.autoHideTargetVisible;
    }

    function check(value, message) {
        if (!value) {
            console.error("AUTOHIDE_TEST_FAIL " + scenario + ": " + message);
            failed = true;
            Qt.quit();
            return;
        }
        checks++;
    }

    // The whole file, then the island reads it again: a key left out takes its value here or its default.
    function writeConfig(values) {
        config.setText(JSON.stringify(Object.assign(
            { islandAutoHideDelayMs: 300, islandAutoHideKeepActivities: true, islandBatteryMode: "never" }, values)));
        UserConfig.reload();
    }

    // As IPC show comes while a notification slides away: once, at its first frame.
    function revealDuringSlideOut() {
        if (!revealArmed || !watch().container.transientSlideOut || island.autoHideProgress >= 1)
            return;
        revealArmed = false;
        revealedDuringSlideOut = true;
        island.showIslandWindow();
    }

    // As a volume key while the capsule, slid away with a panel, still shrinks to rest.
    function volumeAfterSlideOut() {
        if (!volumeArmed || island.autoHideProgress > 0.001)
            return;
        volumeArmed = false;
        // Once the island has switched to the resting layout.
        Qt.callLater(() => {
            check(watch().container.islandState === "normal" && !capsuleAtTargetSize(),
                "the control center slid away: the capsule still shrinks to rest");
            volume();
            check(Math.abs(capsule().height - capsule().targetHeight) < 0.5, "slid away, a volume display while the capsule "
                + "shrinks: at the target height at once, " + capsule().height + " of " + capsule().targetHeight);
            test.volumeCame = true;
        });
    }

    function checkMidSlide() {
        if (!midSlideArmed || island.autoHideProgress <= 0.001 || island.autoHideProgress >= 1)
            return;
        midSlideArmed = false;
        midSlideChecks++;
        checkJump("sliding in, at " + island.autoHideProgress);
    }

    function cover(covered) {
        watch().windowCovered = covered;
    }

    // As the pointer entering the capsule.
    function hover() {
        const find = item => item.suppressNextClick !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        find(watch().container).entered();
    }

    // The resting capsule's layer, whose sections the cover area adds up.
    function resting() {
        const find = item => item.widestLeftSectionWidth !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(watch().container);
    }

    function clock() {
        return Array.from(island.contentItem.children).find(item => item.islandTime !== undefined);
    }

    // The island's system state, whose battery capacity the harness sets over the machine's own.
    function batteryState() {
        const find = item => item.lyricsCavaActive !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(watch().container);
    }

    // The control center's layer, while it is loaded.
    function controlCenter() {
        const find = item => item.toggleConnectivityOverlay !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(watch().container);
    }

    // The popup's layer in `container`, while the popup shows.
    function popupLayer(container) {
        const find = item => item.expansionToggleRequested !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(container);
    }

    // The island's player state, whose track the music title comes from.
    function media() {
        const find = item => item.restingText !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(watch().container);
    }

    // How far left of the clock the cover area reaches.
    function leftOfClock() {
        return island.screen.width * island.userConfig.islandPositionX / 100 - resting().centerSectionWidth / 2 - island.coverArea.x;
    }

    // Whether the cover area reaches `width` px left of the clock.
    function coversLeft(width) {
        return Math.abs(leftOfClock() - width) < 0.5;
    }

    // A player playing `title`, as the island's player state holds it.
    function playing(title) {
        return { trackTitle: title, playbackState: MprisPlaybackState.Playing };
    }

    // After another lyric line of the same track: the cover area as wide as the widest line drawn
    // in it, so never narrower than before, and never wider than the widest music section.
    function checkLine() {
        const line = "\"" + resting().musicText.slice(0, 20) + "\"";
        test.widestLine = Math.max(test.widestLine, resting().leftSectionWidth);
        check(coversLeft(test.widestLine), line + ": the cover area as wide as the widest line of the track");
        check(leftOfClock() > test.areaLeft - 0.5, line + ": the cover area no narrower than before");
        check(leftOfClock() < resting().widestLeftSectionWidth + 0.5, line + ": the cover area no wider than at its widest");
        test.areaLeft = leftOfClock();
    }

    // Lyric lines of one track, short and long by turns, one of them longer than the island has room for.
    readonly property var lyricLines: ["A medium line", "Song", "An even longer lyric line than that one", "Oh",
        "A medium line", "La la la ".repeat(20), "Song", "A medium line", "Oh", "Hi"]

    // As the Open pill, Escape and an action of the app's own on a popup's layer.
    readonly property var popupCloses: [["opened", layer => layer.actionTriggered("default")],
        ["closed by Escape", layer => layer.closeRequested()],
        ["an app action run", layer => layer.actionTriggered("snooze")]]

    function addSecondIsland() {
        secondIsland.active = true;
        check(secondIsland.item && Registry.watches.length === 2, "a second island");
        // As shell.qml: every island gets each notification.
        const windows = { forEachWindow: callback => islands().forEach(callback) };
        islands().forEach(window => window.shellRootController = windows);
    }

    function islands() {
        return secondIsland.active ? [island, secondIsland.item] : [island];
    }

    // As shell.qml: the list first, then the popups. Returns whether an island shows one.
    function present(raw, mode) {
        const record = NotificationText.normalizeNotification(raw);
        if (mode === "update")
            sharedLog.update(record);
        else
            sharedLog.add(record);
        return islands().map(window => window.presentNotificationRecord(record, mode)).includes(true);
    }

    // As shell.qml for a notification dismissed or closed by its app.
    function forget(id) {
        sharedLog.drop(id);
        islands().forEach(window => window.removeNotification(id));
    }

    function notify(timeoutMs) {
        return present({ id: 7, appName: "Test", summary: "Hello", body: "", expireTimeoutMs: timeoutMs }, "popup");
    }

    // Wider and taller than notify's.
    function notifyLonger(timeoutMs) {
        present({ id: 8, appName: "Test", summary: "Hello again",
            body: "Boarding in five minutes at the north pier", expireTimeoutMs: timeoutMs }, "popup");
    }

    // Critical urgency: a red outline, no timeout.
    function notifyCritical() {
        return present({ id: 9, appName: "Test", summary: "Low tide", body: "", urgency: 2 }, "popup");
    }

    // Critical, with an app name and a body for checkUrgentBack.
    function urgentRecord(id, summary) {
        return { id: id, appName: "Harbor", summary: summary, body: "Boats stay in", urgency: 2 };
    }

    function notifyUrgent(id, summary) {
        return present(urgentRecord(id, summary), "popup");
    }

    // On screen: the critical popup of notifyUrgent(id, summary), with all its text, and no timer to end it.
    function checkUrgentBack(what, id, summary, container) {
        if (container === undefined)
            container = watch().container;
        check(container.openState === "notification" && container.notificationId === id
            && container.notificationSummary === summary, what + ": the critical popup " + id + " shows, state "
            + container.openState + ", id " + container.notificationId + ", summary " + container.notificationSummary);
        check(container.notificationAppName === "Harbor" && container.notificationBody === "Boats stay in",
            what + ": with its app name and body, " + container.notificationAppName + " / " + container.notificationBody);
        check(!findAutoHideTimer(container).running, what + ": no auto-hide timer running");
    }

    // After a close, with test.mark set before it: at rest, nothing came up.
    function checkNothingAfter(what) {
        const states = statesSince(test.mark);
        check(watch().container.islandState === "normal" && (states === "" || states === "normal"),
            what + ": nothing after it closes, " + states);
    }

    // As a click on the notification.
    function toggleExpansion() {
        check(watch().container.toggleNotificationExpansionIfNeeded(), "the notification expands or collapses");
    }

    function volume() {
        watch().container.showTransientCapsule("\ueb75", 0.5);
    }

    // The player's layer in `container`, with its timer page, while the player is open.
    function timerPage(container) {
        const find = item => item.openTimerPage !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(container);
    }

    function timerBubble(container) {
        const find = item => item.objectName === "timerBubble" ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(container);
    }

    // A Text in `container`, drawn, that starts with `text`.
    function showsText(container, text) {
        const find = item => {
            if (!item.visible || item.opacity === 0)
                return false;
            // As in checkFonts.
            if (item instanceof ListView)
                item.forceLayout();
            return item instanceof Text && item.text.startsWith(text) || Array.from(item.children).some(find);
        };
        return find(container);
    }

    function record() {
        test.recording = { container: watch().container, changes: [], modes: [], zone: [], slidOut: false,
            lowestProgress: island.autoHideProgress };
    }

    function statesSince(from) {
        return recording.changes.slice(from).map(change => change.state).join(" ");
    }

    // On screen, not sliding away: the popup of notification `id` with `summary`.
    function popupIs(id, summary) {
        const container = watch().container;
        return container.openState === "notification" && container.notificationId === id
            && container.notificationSummary === summary;
    }

    function dictationShows() {
        const container = watch().container;
        return container.islandState === "split" && container.dictationMode;
    }

    // As voxtype starting to record.
    function startDictation() {
        dictation.dictationStartedAtMs = Date.now();
        dictation.dictationState = "recording";
    }

    // As voxtype going idle before its outcome is in: the grace keeps the capsule up until endGrace().
    function idleIntoGrace() {
        dictation.dictationGrace = true;
        dictation.dictationState = "idle";
    }

    function endGrace() {
        dictation.dictationGrace = false;
    }

    // As shell.qml ends a session with no result to flash: idle, then the grace ends.
    function endDictation() {
        idleIntoGrace();
        endGrace();
    }

    // As voxtype ending with a failed outcome: no grace and no result, so dictationShowing turns false with the state.
    function failDictation() {
        dictation.dictationState = "idle";
    }

    // As shell.qml ending a session with a result: it goes up before the state turns idle, and clears after its flash.
    function endDictationWithResult() {
        dictation.dictationResult = { chars: 12, limit: 0 };
        dictation.dictationState = "idle";
    }

    // As a left click on the volume display: what the capsule's click handler runs in state split.
    function clickOsd(action) {
        check(!watch().container.toggleNotificationExpansionIfNeeded(), "a click on the volume display expands nothing");
        watch().container.handleConfiguredClickAction(action);
    }

    function findAutoHideTimer(container) {
        const find = item => {
            for (const timer of item.resources)
                if (timer.objectName === "autoHideTimer")
                    return timer;
            for (const child of item.children) {
                const found = find(child);
                if (found)
                    return found;
            }
            return null;
        };
        return find(container || watch().container);
    }

    // Fires the auto-hide Timer early, as when the animation clock runs ahead of the wall clock.
    function fireAutoHideEarly() {
        const timer = findAutoHideTimer();
        check(timer && timer.running, "the auto-hide Timer is armed");
        timer.triggered();
    }

    // As the pointer touching the screen edge and moving away again.
    function touchEdge() {
        island.showAutoHiddenIsland("edge");
        island.scheduleAutoHide();
    }

    function layer() {
        return island.WlrLayershell.layer;
    }

    // The capsule that changes its size between the island's forms.
    function capsule() {
        const find = item => item.baseTargetWidth !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(watch().container);
    }

    function capsuleAtTargetSize() {
        return Math.abs(capsule().height - capsule().targetHeight) < 0.5
            && Math.abs(capsule().displayedWidth - capsule().baseTargetWidth) < 0.5;
    }

    // Right after a change that starts out of sight: its size and content at once.
    function checkJump(what) {
        check(capsuleAtTargetSize(), what + ": the capsule at its target size at once, width " + capsule().displayedWidth
            + " of " + capsule().baseTargetWidth + ", height " + capsule().height + " of " + capsule().targetHeight);
        check(resting().opacity === 0, what + ": no resting content, its opacity " + resting().opacity);
        const layers = incomingLayers();
        check(layers.length > 0 && layers.every(item => item.opacity === 1),
            what + ": the incoming content opaque, " + layers.map(item => item.opacity));
    }

    // The layers shown for the island's current form, other than the resting one.
    function incomingLayers() {
        const found = [];
        const walk = item => {
            if (item.showCondition === true && item.widestLeftSectionWidth === undefined)
                found.push(item);
            Array.from(item.children).forEach(walk);
        };
        walk(watch().container);
        return found;
    }

    // Checks every visible, non-transparent text item: icon-family ones hold no letter or digit and draw in Symbols
    // Nerd Font; all others hold no icon and ask for and draw in Inter. Each of `kinds` ("icon", "text", "input") must
    // match at least one item.
    function checkFonts(what, kinds) {
        // The private-use code points: U+E000 to U+F8FF, and planes 15 and 16 as surrogate pairs.
        const icon = /[\uE000-\uF8FF]|[\uDB80-\uDBFF][\uDC00-\uDFFF]/g;
        // A letter has a case.
        const hasLetterOrDigit = text => /[0-9]/.test(text) || text.toUpperCase() !== text.toLowerCase();
        const described = item => "\"" + String(item.text).replace(icon, character => "\\u" + character.codePointAt(0).toString(16))
            .slice(0, 40) + "\" (" + item.font.family + ", drawn in " + drawnFamily(item) + ")";
        const lettersInIcons = [], iconsElsewhere = [], iconsInText = [], textElsewhere = [];
        const checked = { icon: 0, text: 0, input: 0 };
        const walk = item => {
            if (!item.visible || item.opacity === 0)
                return;
            // A view makes its rows when the window lays it out, which this hidden window never does.
            if (item instanceof ListView || item instanceof GridView)
                item.forceLayout();
            if (item instanceof Text || item instanceof TextInput || item instanceof TextEdit) {
                const text = String(item.text);
                const hasIcon = text.search(icon) !== -1;
                if (!(item instanceof Text))
                    checked.input++;
                if (item.font.family === island.iconFontFamily) {
                    if (hasLetterOrDigit(text))
                        lettersInIcons.push(described(item));
                    if (hasIcon) {
                        checked.icon++;
                        if (drawnFamily(item) !== "Symbols Nerd Font")
                            iconsElsewhere.push(described(item));
                    }
                } else {
                    if (text.trim() !== "")
                        checked.text++;
                    if (hasIcon)
                        iconsInText.push(described(item));
                    // With no other font here, one that sets no family draws in Inter too.
                    if (item.font.family !== "Inter" || drawnFamily(item) !== "Inter")
                        textElsewhere.push(described(item));
                }
            }
            Array.from(item.children).forEach(walk);
        };
        let top = watch().container;
        while (top.parent)
            top = top.parent;
        walk(top);
        check(lettersInIcons.length === 0, what + ": icon Texts hold no letter or digit: " + lettersInIcons.join(", "));
        check(iconsElsewhere.length === 0, what + ": icons draw in Symbols Nerd Font: " + iconsElsewhere.join(", "));
        check(iconsInText.length === 0, what + ": text holds no icon: " + iconsInText.join(", "));
        check(textElsewhere.length === 0, what + ": text asks for and draws in Inter: " + textElsewhere.join(", "));
        check(kinds.every(kind => checked[kind] > 0), what + ": checked at least one of " + kinds.join(", ") + ", "
            + JSON.stringify(checked));
    }

    // The family the item draws in. TextInput and TextEdit have no fontInfo.
    function drawnFamily(item) {
        if (item instanceof Text)
            return item.fontInfo.family;
        const probe = fontProbe.createObject(null, { font: item.font });
        const family = probe.fontInfo.family;
        probe.destroy();
        return family;
    }

    function outlineIsTarget() {
        return Qt.colorEqual(capsule().outlineColor, capsule().targetOutlineColor);
    }

    // A change in sight: the capsule passes between its start and target size, and reaches the target no sooner
    // than 150 ms after the change. Animation time can lag the wall clock under load, so no upper bound.
    function startMorph(what, change) {
        const from = { width: capsule().displayedWidth, height: capsule().height };
        change();
        check(!capsuleAtTargetSize(), what + ": not at its target size at once");
        test.morph = { what: what, at: Date.now(), from: from, between: false, reached: 0 };
        test.tracked = capsule();
    }

    function noteMorph() {
        const morph = test.morph;
        if (!morph || morph.reached)
            return;
        const inside = (value, a, b) => Math.min(a, b) + 0.5 < value && value < Math.max(a, b) - 0.5;
        if (inside(capsule().displayedWidth, morph.from.width, capsule().baseTargetWidth)
                || inside(capsule().height, morph.from.height, capsule().targetHeight))
            morph.between = true;
        // Exactly: the easing comes within half a pixel well before the end.
        if (capsule().displayedWidth === capsule().baseTargetWidth && capsule().height === capsule().targetHeight)
            morph.reached = Date.now();
    }

    function checkMorph() {
        const morph = test.morph;
        check(morph.between && morph.reached - morph.at >= 100, morph.what + ": morphs, between start and target: "
            + morph.between + ", at the target " + (morph.reached ? morph.reached - morph.at + " ms" : "never") + " after the change");
        test.morph = null;
    }

    // As startMorph for the capsule's fade in once the window is exposed.
    function startFade(what, change) {
        change();
        test.fade = { what: what, at: Date.now(), between: false, reached: 0 };
        test.tracked = capsule();
    }

    function noteFade() {
        const fade = test.fade;
        if (!fade || fade.reached)
            return;
        if (capsule().opacity > 0.01 && capsule().opacity < 0.99)
            fade.between = true;
        if (capsule().opacity === 1)
            fade.reached = Date.now();
    }

    function checkFade() {
        const fade = test.fade;
        check(fade.between && fade.reached - fade.at >= 100, fade.what + ": fades in: " + fade.between + ", opaque "
            + (fade.reached ? fade.reached - fade.at + " ms" : "never") + " after");
        test.fade = null;
    }

    // The resting island alone goes to Top, once the capsule has its resting size and is not sliding.
    function noteLayerChange() {
        layerChanges++;
        if (layer() !== WlrLayer.Top)
            return;
        topProgress = island.autoHideProgress;
        const state = watch().container.islandState;
        check(state === "normal", "Top with the island in state " + state);
        check(topProgress === 0 || topProgress === 1, "Top while sliding, at " + topProgress);
        check(!island.anyConnectivityDetailMounted, "Top with a connectivity popup drawn");
        // Later: during the change of islandState that brings this, the capsule may not follow it yet.
        Qt.callLater(() => check(capsuleAtTargetSize(), "Top with the capsule still changing its size: height "
            + capsule().height + " of " + capsule().targetHeight + ", width " + capsule().displayedWidth + " of "
            + capsule().baseTargetWidth));
    }

    // Hidden by IPC, the island shows for these and is gone again after them.
    readonly property var panelsWhileHidden: [
        ["toggleGlanceWindow", "closeGlanceWindow"], ["showGlanceWindow", "closeGlanceWindow"],
        ["togglePrivacyHudWindow", "closePrivacyHudWindow"], ["showPrivacyHudWindow", "closePrivacyHudWindow"]
    ].reduce((steps, [open, close]) => steps.concat([
        [450, () => island[open]()],
        [300, () => { check(shown(), "hidden by IPC: shown by " + open); island[close](); }],
        [450, () => check(!shown(), "a hide by IPC holds after " + open)],
    ]), [[50, () => island.hideIslandWindow()]]).concat([
        [50, () => { island.toggleControlCenterWindow(); island.controlCenterRef.wifiPendingPasswordSsid = "Test"; }],
        [300, () => {
            check(shown(), "hidden by IPC: the control center shows with a password prompt");
            island.controlCenterRef.wifiPendingPasswordSsid = "";
            island.toggleControlCenterWindow();
        }],
        [450, () => check(!shown(), "a hide by IPC holds after a password prompt")],
    ])

    function historyHas(id) {
        for (let i = 0; i < sharedLog.count; i++) {
            if (sharedLog.get(i).id === id)
                return true;
        }
        return false;
    }

    // With `what` open (the island in `state`), a popup-mode notification and a critical one go to the list
    // and show no popup; presenting them reports that no popup was shown.
    function checkNoPopup(what, state) {
        const container = watch().container;
        sharedLog.clear();
        [[7, notify], [9, notifyCritical]].forEach(([id, present]) => {
            check(present(0) === false, what + ": presenting notification " + id + " reports no popup");
            check(container.islandState === state,
                what + ": the state stays " + state + " after notification " + id + ", it is " + container.islandState);
            check(!container.notificationLayerVisible, what + ": no popup layer for notification " + id);
            check(historyHas(id), what + ": notification " + id + " in the list");
        });
    }

    readonly property var userPanels: [
        ["expanded", "togglePlayerWindow"], ["control_center", "toggleControlCenterWindow"],
        ["notification_center", "toggleNotificationCenterWindow"], ["file_shelf", "toggleFileShelfWindow"],
        ["clipboard", "toggleClipboardWindow"], ["weather", "toggleWeatherWindow"],
        ["calendar", "toggleCalendarWindow"], ["glance", "toggleGlanceWindow"],
        ["privacy_hud", "togglePrivacyHudWindow"]
    ]

    // Each step runs the given time after the one before.
    readonly property var scenarios: ({
        "smart": [
            [300, () => {
                check(shown() && zoneAtStart === 0 && !island.exclusiveZoneTargetActive, "uncovered: shown, no reserved space");
                check(island.autoHideRevealHeight === 0, "uncovered: no reveal strip");
                watch().pointerInside = true;
                cover(true);
            }],
            [500, () => { check(shown(), "covered with the pointer on it: stays"); watch().pointerInside = false; }],
            [100, () => check(shown(), "pointer gone: waits for the delay")],
            [350, () => { check(!shown(), "pointer gone: hides after the delay"); cover(false); }],
            [50, () => { check(shown(), "uncovered: back"); cover(true); }],
            [50, () => {
                check(!shown(), "covered: hides at once, not after the delay");
                check(island.autoHideRevealHeight === (island.outputBeyondEdge ? 10 : 2), "covered: a 2 px reveal strip, 10 with a screen beyond the edge");
            }],
            [250, () => { check(island.autoHideProgress === 0, "covered: slid out"); cover(false); }],
            [50, () => {
                check(shown() && island.autoHideProgress > 0.3, "uncovered: slides in, fast at first");
                island.hideIslandWindow();
            }],
            [50, () => { check(!shown(), "hidden by IPC"); cover(true); }],
            [50, () => { check(!shown(), "hidden by IPC, covered"); cover(false); }],
            [50, () => { check(!shown(), "a hide by IPC holds after uncovering"); cover(true); island.showIslandWindow(); }],
            [50, () => { check(shown(), "covered: shown by IPC"); island.hideIslandWindow(); }],
            [50, () => { check(!shown(), "covered: hidden by IPC"); cover(false); }],
            [50, () => { check(!shown(), "a hide by IPC while covered holds after uncovering"); island.showIslandWindow(); }],
            [50, () => { check(shown(), "shown by IPC"); watch().pointerInside = true; cover(true); }],
            [50, () => { watch().pointerInside = false; }],
            [100, () => cover(false)],
            [450, () => {
                check(shown(), "a hide timer started while covered does not fire after uncovering");
                cover(true);
            }],
            [50, () => {
                check(!shown() && island.autoHideProgress > 0.8, "covered: slides away, slowly at first");
                island.toggleControlCenterWindow();
            }],
            [300, () => {
                check(shown(), "covered: the control center shows");
                check(!island.exclusiveZoneTargetActive, "covered: the control center reserves no space");
                island.toggleControlCenterWindow();
            }],
            [450, () => { check(!shown(), "covered: closing the control center slides the island away"); cover(false); }],
            [50, () => island.toggleControlCenterWindow()],
            [300, () => { check(shown(), "uncovered: the control center shows"); cover(true); }],
            [300, () => { check(shown(), "covered while open: stays"); island.toggleControlCenterWindow(); }],
            [450, () => { check(!shown(), "covered: closing slides the island away"); notify(500); }],
            [150, () => {
                check(shown(), "covered: a notification shows");
                check(!island.exclusiveZoneTargetActive, "covered: a notification reserves no space");
            }],
            [900, () => { check(!shown(), "covered: the notification slides away"); cover(false); }],
            [50, () => notify(500)],
            [150, () => check(shown() && !island.exclusiveZoneTargetActive, "uncovered: a notification reserves no space")],
            [900, () => {
                check(shown(), "uncovered: the island stays after the notification");
                watch().container.restingMusicVisible = true;
                cover(true);
            }],
            [100, () => {
                check(!shown(), "covered: music does not keep the island with Stay off");
                island.hideIslandWindow();
                island.toggleControlCenterWindow();
            }],
            [300, () => {
                check(shown(), "covered, hidden by IPC: the control center shows");
                hover();
                island.toggleControlCenterWindow();
            }],
            [450, () => { check(!shown(), "covered: closing slides the island away"); cover(false); }],
            [50, () => check(!shown(), "a hide by IPC while covered holds after a hovered panel and uncovering")],
        ].concat(panelsWhileHidden),
        // A fullscreen window also covers the island, as driftwm reports it.
        "smart-stay": [
            [300, () => {
                check(shown(), "uncovered: shown");
                watch().container.restingMusicVisible = true;
                cover(true);
            }],
            [100, () => {
                check(shown(), "covered: music keeps the island with Stay on");
                watch().container.restingMusicVisible = false;
            }],
            [50, () => { check(!shown(), "covered: the music gone, hides at once"); watch().container.restingMusicVisible = true; }],
            [50, () => { check(shown(), "covered: the music back, shown again"); watch().fullscreenWindow = true; }],
            [50, () => { check(!shown(), "a fullscreen window: hides at once, music or not"); watch().fullscreenWindow = false; }],
            [50, () => { check(shown(), "the fullscreen window gone, another still over the island: music keeps it"); watch().fullscreenWindow = true; }],
            [50, () => { check(!shown(), "fullscreen again: hidden"); touchEdge(); }],
            [50, () => check(shown(), "fullscreen: the screen edge shows the island")],
            [400, () => { check(!shown(), "fullscreen: hides again after the edge"); notify(500); }],
            [150, () => check(shown(), "fullscreen: a notification shows")],
            [900, () => { check(!shown(), "fullscreen: the notification slides away"); watch().fullscreenWindow = false; cover(false); }],
            [50, () => { check(shown(), "nothing over the island: shown"); watch().fullscreenWindow = true; }],
            [50, () => { check(!shown(), "a fullscreen window alone over the island: hides at once, music or not"); watch().fullscreenWindow = false; }],
            [50, () => check(shown(), "the fullscreen window gone, nothing over the island: shown again")],
        ],
        "smart-stay-battery": [
            [300, () => {
                check(shown(), "uncovered: shown");
                // The backend's own battery signal would set the capacity again.
                Array.from(batteryState().resources).find(o => o.target === SysBackend).enabled = false;
                batteryState().batteryCapacity = 0;
                cover(true);
            }],
            [100, () => { check(!shown(), "covered, no battery: hides at once"); batteryState().batteryCapacity = 80; }],
            [50, () => { check(shown(), "covered: the battery alone keeps the island with Stay on"); watch().fullscreenWindow = true; }],
            [50, () => { check(!shown(), "a fullscreen window: hides at once, battery or not"); watch().fullscreenWindow = false; }],
            [50, () => { check(shown(), "the fullscreen window gone, another still over the island: the battery keeps it"); batteryState().batteryCapacity = 0; }],
            [50, () => check(!shown(), "covered: the battery gone, hides at once")],
        ],
        "covered-at-start": [
            [400, () => {
                check(!shown() && progressAtStart === 0 && progressChanges === 0, "covered at start: hidden from the first frame");
                check(zoneAtStart === 0, "covered at start: no reserved space");
                cover(false);
            }],
            [50, () => check(shown(), "uncovered: shown")],
        ],
        "music-at-start": [
            [400, () => check(!shown() && progressAtStart === 0 && progressChanges === 0,
                "covered over the music section at start: hidden from the first frame")],
        ],
        "music-title": [
            [300, () => {
                check(coversLeft(0), "no music: the cover area starts at the clock");
                media().activePlayer = playing("A somewhat longer first track");
            }],
            [50, () => {
                check(coversLeft(resting().leftSectionWidth), "a player plays: the cover area as wide as the drawn title");
                test.areaLeft = leftOfClock();
                media().activePlayer = null;
                check(coversLeft(resting().leftSectionWidth), "a player quits: at once the cover area as wide as the cover and bars drawn");
                check(leftOfClock() < resting().widestLeftSectionWidth - 0.5, "a player quits: the cover area not at its widest");
            }],
            [50, () => {
                check(resting().musicVisible && resting().musicText === "", "a player that quit: its cover and bars stay a moment, without a title");
                check(coversLeft(resting().leftSectionWidth), "a player that quit: the cover area as wide as the cover and bars drawn");
                check(leftOfClock() < test.areaLeft - 0.5, "a player that quit: the cover area narrower than with its title");
            }],
            // The music section goes 2 s after its player quit.
            [2500, () => {
                check(coversLeft(0), "the music section gone after the player quit: the cover area starts at the clock");
                // From here the music section is shown by hand, for players that do not play.
                watch().container.restingMusicVisible = true;
                media().activePlayer = { trackTitle: "A somewhat longer first track" };
            }],
            [50, () => {
                check(coversLeft(resting().leftSectionWidth), "a title: the cover area as wide as the drawn section");
                check(leftOfClock() < resting().widestLeftSectionWidth - 0.5, "a title: the cover area narrower than at its widest");
                test.areaLeft = leftOfClock();
                media().activePlayer = { trackTitle: "Song" };
            }],
            [50, () => {
                check(resting().musicText === "Song", "the next track: its title drawn");
                check(coversLeft(resting().leftSectionWidth), "the next track: the cover area as wide as its drawn title");
                check(leftOfClock() < test.areaLeft - 0.5, "the next track, a shorter title: a narrower cover area");
                test.areaLeft = leftOfClock();
                // Lyric lines of this track from here on.
                resting().musicText = "A somewhat longer lyric line";
            }],
            [50, () => {
                check(coversLeft(resting().leftSectionWidth), "a longer line: the cover area as wide as the drawn section");
                check(leftOfClock() > test.areaLeft + 0.5, "a longer line: a wider cover area");
                test.areaLeft = leftOfClock();
                test.widestLine = leftOfClock();
                resting().musicText = "Song";
            }],
            [50, () => {
                check(resting().leftSectionWidth < test.areaLeft - 0.5, "the short line again: drawn narrower");
                check(coversLeft(test.areaLeft), "the short line again, same track: the cover area stays as wide as for the longer line");
            }],
        ].concat(lyricLines.map(line => [50, () => { checkLine(); resting().musicText = line; }]), [
            [50, () => {
                checkLine();
                watch().container.restingMusicVisible = false;
            }],
            [50, () => {
                check(coversLeft(0), "music gone: the cover area starts at the clock again");
                watch().container.restingMusicVisible = true;
                check(leftOfClock() > resting().leftSectionWidth - 0.5, "music back: at once the cover area at least as wide as the drawn line");
            }],
            [50, () => {
                check(coversLeft(resting().leftSectionWidth), "music back: the cover area as wide as the drawn line");
                check(leftOfClock() < test.areaLeft - 0.5, "music back: the cover area narrower than before the music went");
                resting().musicText = "A somewhat longer lyric line";
            }],
            [50, () => {
                test.areaLeft = leftOfClock();
                resting().musicText = "";
            }],
            [50, () => {
                check(coversLeft(resting().leftSectionWidth), "no line, nothing playing: the cover area as wide as the cover and bars drawn");
                media().activePlayer = playing("Song");
            }],
            [50, () => {
                check(coversLeft(resting().widestLeftSectionWidth), "no line yet, a player plays: the cover area at its widest");
                resting().musicText = "Song";
            }],
            [50, () => {
                check(coversLeft(resting().leftSectionWidth), "a short line after none: the cover area as wide as the drawn line");
                check(leftOfClock() < test.areaLeft - 0.5, "a short line after none: the cover area narrower than for the longer line before");
                resting().musicText = "An even longer lyric line than that one";
            }],
            [50, () => {
                test.areaLeft = leftOfClock();
                // The next track while the last line of this one is still drawn.
                media().activePlayer = playing("Hi");
            }],
            [50, () => {
                check(coversLeft(test.areaLeft), "the next track, the line before still drawn: the cover area as wide as that line");
                resting().musicText = "Hi";
            }],
            [50, () => {
                check(coversLeft(resting().leftSectionWidth), "the next track's title: the cover area as wide as it, not as the last line of the track before");
                check(leftOfClock() < test.areaLeft - 0.5, "the next track's title: the cover area narrower than for the last line before");
            }],
        ]),
        "no-source": [
            [300, () => {
                check(shown() && zoneAtStart > 0 && zoneAtStart === island.baseExclusiveZone, "no source: shown with reserved space");
                cover(true);
            }],
            [400, () => check(shown() && island.exclusiveZoneTargetActive && island.autoHideRevealHeight === 0,
                "no source: covering changes nothing")],
        ].concat(panelsWhileHidden),
        "always": [
            [300, () => {
                check(watch().active, "Always with Stay on: a watch for fullscreen windows");
                check(!shown(), "always: hidden at start");
                watch().container.restingMusicVisible = true;
            }],
            [100, () => {
                check(shown(), "always: music keeps the island with keep-activities");
                watch().fullscreenWindow = true;
            }],
            [100, () => check(shown(), "a fullscreen window: waits for the delay")],
            [300, () => { check(!shown(), "a fullscreen window: hides after the delay, music or not"); touchEdge(); }],
            [50, () => check(shown(), "fullscreen: the screen edge shows the island")],
            [400, () => { check(!shown(), "fullscreen: hides again after the edge"); watch().fullscreenWindow = false; }],
            [50, () => check(shown(), "the fullscreen window gone: music shows the island")],
            [450, () => {
                check(shown(), "the fullscreen window gone: music keeps the island");
                watch().container.restingMusicVisible = false;
            }],
            [500, () => { check(!shown(), "always: hides after the music"); island.hideIslandWindow(); }],
            [50, () => {
                check(!shown(), "always: hidden by IPC");
                writeConfig({ islandAutoHideEnabled: false });
            }],
            [50, () => check(shown(), "a change of the mode forgets the hide by IPC")],
        ],
        "always-default": [
            [300, () => {
                check(!watch().active, "Always with Stay off: no cover watch");
                check(!shown(), "always: hidden at start");
                watch().container.restingMusicVisible = true;
            }],
            [100, () => { check(!shown(), "Stay off by default: music does not show the island"); touchEdge(); }],
            [50, () => check(shown(), "the screen edge shows the island")],
            [400, () => check(!shown(), "Stay off by default: hides after the delay, music or not")],
        ],
        "clock-in-sight": [
            [300, () => { check(!clock().inSight, "hidden at start: the clock is out of sight"); touchEdge(); }],
            [100, () => {
                check(clock().inSight, "shown: in sight");
                check(clock().showSeconds && resting().showSeconds && /^\d\d:\d\d:\d\d$/.test(resting().timeText),
                    "the island shows seconds, " + resting().timeText);
                remap().exposed = false;
            }],
            [0, () => { check(!clock().inSight, "the window not exposed: out of sight"); remap().exposed = true; }],
            [0, () => { check(clock().inSight, "exposed: in sight again"); island.toggleControlCenterWindow(); }],
            [400, () => { check(!clock().inSight, "the control center open: out of sight"); island.toggleControlCenterWindow(); }],
            [700, () => { check(!clock().inSight, "hidden again: out of sight"); touchEdge(); }],
            [100, () => check(clock().inSight, "shown again: in sight")],
        ],
        "always-battery": [
            [300, () => {
                Array.from(batteryState().resources).find(o => o.target === SysBackend).enabled = false;
                batteryState().batteryCapacity = 0;
            }],
            [100, () => { check(!shown(), "always, no battery: hidden"); batteryState().batteryCapacity = 80; }],
            [100, () => { check(shown(), "always: the battery alone keeps the island with Stay on"); watch().fullscreenWindow = true; }],
            [450, () => { check(!shown(), "a fullscreen window: hidden, battery or not"); watch().fullscreenWindow = false; }],
            [100, () => check(shown(), "the fullscreen window gone: the battery keeps the island")],
        ],
        "mode-change-fullscreen": [
            [300, () => { check(shown(), "uncovered: shown"); watch().fullscreenWindow = true; }],
            [50, () => {
                check(!shown(), "When covered, a fullscreen window: hidden");
                watch().container.restingMusicVisible = true;
                writeConfig({ islandAutoHideEnabled: true });
            }],
            [50, () => check(!shown(), "changed to Always: a fullscreen window still hides the island, music or not")],
            [450, () => { check(!shown(), "Always: hidden after the delay too"); watch().fullscreenWindow = false; }],
            [50, () => { check(shown(), "the fullscreen window gone: music keeps the island"); watch().fullscreenWindow = true; }],
            [450, () => check(!shown(), "a fullscreen window again: hidden")],
        ],
        // Without a compositor that reports fullscreen windows, Stay holds.
        "always-no-source": [
            [300, () => {
                watch().fullscreenWindow = true;
                watch().container.restingMusicVisible = true;
            }],
            [500, () => check(shown(), "no source: music keeps the island")],
        ],
        "always-disabled": [
            // As `flotsam island disableAutoHide`.
            [300, () => island.shellRootController = { islandAutoHideRuntimeEnabled: false }],
            [50, () => check(shown(), "always, disabled by IPC: shown")],
        ].concat(panelsWhileHidden),
        "never": [
            [300, () => {
                check(!watch().active, "never: no cover watch");
                check(shown() && zoneAtStart > 0, "never: shown with reserved space");
            }],
        ].concat(panelsWhileHidden),
        // Each change to Top is checked as it happens (noteLayerChange).
        "layers": [
            [300, () => { check(layer() === WlrLayer.Top, "at rest: Top"); notify(500); }],
            [150, () => check(layer() === WlrLayer.Overlay, "a notification: Overlay")],
            [1300, () => { check(layer() === WlrLayer.Top, "the notification gone: Top"); volume(); }],
            [100, () => check(layer() === WlrLayer.Overlay, "the volume display: Overlay")],
            [1500, () => { check(layer() === WlrLayer.Top, "the volume display gone: Top"); island.toggleControlCenterWindow(); }],
            [300, () => { check(layer() === WlrLayer.Overlay, "the control center: Overlay"); island.toggleControlCenterWindow(); }],
            [400, () => { check(layer() === WlrLayer.Top, "the control center closed: Top"); island.showGlanceWindow(); }],
            [300, () => { check(layer() === WlrLayer.Overlay, "the glance panel: Overlay"); island.closeGlanceWindow(); }],
            [400, () => { check(layer() === WlrLayer.Top, "the glance panel closed: Top"); island.toggleStandalonePowerDetail(); }],
            [300, () => {
                check(island.anyConnectivityDetailMounted && layer() === WlrLayer.Overlay, "the battery popup: Overlay");
                island.toggleStandalonePowerDetail();
            }],
            [100, () => check(layer() === WlrLayer.Overlay, "the battery popup fading out: Overlay")],
            [300, () => {
                check(layer() === WlrLayer.Top, "the battery popup gone: Top");
                test.changesBefore = layerChanges;
                test.widthBefore = capsule().displayedWidth;
                watch().container.restingMusicVisible = true;
            }],
            [300, () => {
                check(capsule().displayedWidth > test.widthBefore + 0.5, "music at rest: a wider capsule");
                test.widthBefore = capsule().displayedWidth;
                resting().musicText = "A somewhat longer lyric line";
            }],
            [300, () => {
                check(capsule().displayedWidth > test.widthBefore + 0.5, "a longer line at rest: a wider capsule");
                watch().container.restingMusicVisible = false;
            }],
            [300, () => {
                check(layerChanges === test.changesBefore, "the capsule changing its size at rest: no layer change");
                notify(0);
            }],
            [300, () => {
                test.changesBefore = layerChanges;
                forget(7);
                // The capsule starts to shrink on the next tick.
                Qt.callLater(() => {
                    check(!capsuleAtTargetSize(), "the notification closed: the capsule still shrinks");
                    volume();
                });
            }],
            [100, () => {
                check(layer() === WlrLayer.Overlay && layerChanges === test.changesBefore, "the volume display during that: never Top");
                // As its timeout does.
                watch().container.smartRestoreState();
                Qt.callLater(() => {
                    check(!capsuleAtTargetSize(), "the volume display closed: the capsule still shrinks");
                    notify(500);
                });
            }],
            [100, () => check(layer() === WlrLayer.Overlay && layerChanges === test.changesBefore, "a notification during that: never Top")],
            [1300, () => {
                check(layer() === WlrLayer.Top, "the notification gone: Top");
                writeConfig({ islandAutoHideEnabled: false, islandAboveFullscreen: true, islandAutoHideKeepActivities: false, islandBatteryMode: "low" });
            }],
            [50, () => check(layer() === WlrLayer.Overlay, "Show over Fullscreen: the resting island on Overlay")],
        ],
        // Revealed during the slide-out of a notification: Overlay until the island is back, then Top.
        "layers-reveal": [
            [300, () => { check(!shown() && layer() === WlrLayer.Top, "always: hidden at start, on Top"); test.revealArmed = true; notify(500); }],
            [1500, () => {
                check(test.revealedDuringSlideOut, "revealed while the notification slid away");
                check(shown() && island.autoHideProgress === 1, "revealed: slid back in");
                check(layer() === WlrLayer.Top && topProgress === 1, "revealed: Top once slid in, at progress " + topProgress);
                check(capsuleAtTargetSize(), "revealed: the capsule at its resting size");
            }],
        ],
        "remap": [
            [300, () => {
                check(!remap().overlay, "at rest: overlay off");
                volume();
            }],
            [100, () => { check(remap().overlay, "the volume display: overlay on"); }],
            [1500, () => {
                check(!remap().overlay, "the volume display gone: overlay off");
                notify(0);
            }],
            [300, () => {
                check(remap().overlay, "a notification: overlay on");
                remap().exposed = false;
                remap().remapping = true;
            }],
            [50, () => {
                check(layer() === WlrLayer.Overlay && island.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                    "a notification while remapping: no keyboard focus");
                remap().exposed = true;
                remap().remapping = false;
            }],
            [50, () => {
                check(island.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand, "a notification, remapping over: on demand");
                forget(7);
            }],
            [1300, () => {
                check(!remap().overlay, "the notification gone: overlay off");
                volume();
            }],
            [100, () => {
                check(remap().overlay, "the volume display again: overlay on");
                remap().exposed = false;
                remap().remapping = true;
            }],
            [1500, () => {
                check(watch().container.islandState === "normal", "the volume display ended while remapping: at rest");
                check(layer() === WlrLayer.Overlay && island.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                    "at rest while remapping: Overlay, no keyboard focus");
                remap().exposed = true;
                remap().remapping = false;
            }],
            [50, () => check(layer() === WlrLayer.Top && !remap().overlay, "at rest, remapping over: Top")],
        ],
        "layers-slide": [
            [300, () => { check(!shown() && layer() === WlrLayer.Top, "always: hidden at start, on Top"); notify(500); }],
            [150, () => check(shown() && layer() === WlrLayer.Overlay, "a notification: shown, on Overlay")],
            [1300, () => {
                check(!shown() && layer() === WlrLayer.Top, "the notification slid away: Top");
                check(topProgress === 0, "Top once out of sight");
            }],
        ],
        // The window not drawn, as under a fullscreen window: a display takes its size and content at
        // once and fades in once the window is exposed.
        "from-hidden-remap": [
            [300, () => {
                remap().exposed = false;
                volume();
                checkJump("not exposed, the volume display");
                check(capsule().opacity === 0, "not exposed, the volume display: transparent");
            }],
            [200, () => {
                checkJump("not exposed, the volume display 200 ms later");
                check(capsule().opacity === 0, "not exposed: still transparent");
                // Ends before the window is drawn, as its timeout does.
                startMorph("a display from hidden ended", () => watch().container.smartRestoreState());
                check(capsule().opacity === 1, "ended while not exposed: the resting island opaque");
            }],
            [400, () => {
                checkMorph();
                check(capsuleAtTargetSize() && layer() === WlrLayer.Top, "at rest again, on Top");
                notify(0);
                checkJump("not exposed, a notification");
                check(capsule().opacity === 0, "not exposed, a notification: transparent");
            }],
            [100, () => {
                checkJump("not exposed, the notification 100 ms later");
                check(capsule().opacity === 0, "not exposed: still transparent");
                startFade("exposed", () => remap().exposed = true);
            }],
            [400, () => {
                checkFade();
                startMorph("seen, expanding the notification", toggleExpansion);
            }],
            [400, () => {
                checkMorph();
                forget(7);
            }],
            // A volume display, then three notifications, each before the window is drawn.
            [400, () => {
                check(capsuleAtTargetSize() && layer() === WlrLayer.Top, "at rest again, on Top");
                remap().exposed = false;
                volume();
                checkJump("not exposed, the volume display again");
            }],
            [100, () => {
                check(layer() === WlrLayer.Overlay, "the volume display: Overlay");
                notify(0);
                checkJump("not exposed, a notification over the volume display");
            }],
            [100, () => {
                notifyLonger(0);
                checkJump("not exposed, a notification over that");
            }],
            [100, () => {
                notifyCritical();
                checkJump("not exposed, a critical notification over that");
                check(capsule().isCriticalNotification && outlineIsTarget(), "not exposed, a critical notification: the outline red at once");
                check(capsule().opacity === 0, "not exposed through four changes: transparent");
            }],
        ],
        // Asked for while the window is still drawn, then mapped again before it draws the display.
        "from-hidden-race": [
            [300, () => {
                volume();
                Qt.callLater(() => {
                    check(!capsuleAtTargetSize() && resting().opacity > 0, "exposed, the volume display: it morphs");
                    remap().exposed = false;
                    remap().remapping = true;
                    checkJump("re-mapped during the morph");
                    check(capsule().opacity === 0, "re-mapped during the morph: transparent");
                });
            }],
            [100, () => {
                checkJump("remapping, 100 ms later");
                check(capsule().opacity === 0, "remapping: still transparent");
                startFade("the new window exposed", () => {
                    remap().exposed = true;
                    remap().remapping = false;
                });
            }],
            [400, () => {
                checkFade();
                watch().container.smartRestoreState();
            }],
            // A critical notification, its outline still turning red.
            [400, () => {
                check(capsuleAtTargetSize() && layer() === WlrLayer.Top, "at rest again, on Top");
                notifyCritical();
                Qt.callLater(() => {
                    check(!outlineIsTarget(), "exposed, a critical notification: the outline turns red over time");
                    remap().exposed = false;
                    remap().remapping = true;
                    check(outlineIsTarget(), "re-mapped during that: the outline red at once");
                    checkJump("re-mapped during the critical notification's morph");
                });
            }],
            [100, () => {
                remap().exposed = true;
                remap().remapping = false;
                forget(9);
            }],
        ],
        // A display that starts while the window is mapped again: nothing is drawn until the re-map is over.
        "from-hidden-remapping": [
            // Between the new window's expose and its first frame.
            [300, () => {
                remap().remapping = true;
                startFade("remapping, exposed, the volume display", volume);
                checkJump("remapping, exposed, the volume display");
                check(capsule().opacity === 0, "remapping, exposed, the volume display: transparent at first");
            }],
            [100, () => {
                checkJump("remapping, exposed, the volume display 100 ms later");
                remap().remapping = false;
            }],
            [400, () => {
                checkFade();
                watch().container.smartRestoreState();
            }],
            // Before the new window is exposed, as after a popup at rest under a fullscreen window.
            [400, () => {
                check(capsuleAtTargetSize() && layer() === WlrLayer.Top, "at rest again, on Top");
                remap().exposed = false;
                remap().remapping = true;
                volume();
                checkJump("remapping, the volume display");
                check(capsule().opacity === 0, "remapping, the volume display: transparent");
            }],
            [100, () => watch().container.smartRestoreState()],
            [100, () => {
                notify(0);
                checkJump("remapping, a notification after the volume display ended");
                check(capsule().opacity === 0, "remapping, a notification after the volume display ended: transparent");
            }],
            [100, () => remap().exposed = true],
            // The fade is over, the new window still not drawn.
            [400, () => {
                check(capsule().opacity === 1, "exposed while remapping: opaque");
                toggleExpansion();
                checkJump("remapping, the notification expanded");
            }],
            [100, () => startMorph("remapping over, the notification collapsed", () => {
                remap().remapping = false;
                toggleExpansion();
            })],
            [400, () => {
                checkMorph();
                forget(7);
            }],
        ],
        // With music at rest the capsule's centre is off the clock: from hidden it moves at once too.
        "from-hidden-music": [
            [300, () => {
                watch().container.restingMusicVisible = true;
                media().activePlayer = { trackTitle: "Harbour Lights" };
            }],
            [400, () => {
                check(Math.abs(capsule().centerShift) > 1, "music at rest: the capsule's centre off the clock, by " + capsule().centerShift);
                remap().exposed = false;
                volume();
                checkJump("not exposed, the volume display over music");
                test.xBefore = capsule().x;
            }],
            [100, () => check(capsule().x === test.xBefore, "not exposed, the volume display over music: in place at once, x "
                + test.xBefore + " then " + capsule().x)],
        ],
        // Always, slid away: a display slides in at its size, with its content.
        "from-hidden-slid": [
            [300, () => {
                check(island.autoHideProgress === 0, "always: slid away at start");
                test.midSlideArmed = true;
                volume();
                checkJump("slid away, the volume display");
            }],
            // It ends, slides away and goes back to rest.
            [2000, () => {
                check(test.midSlideChecks === 1, "the volume display: checked while it slid in");
                check(island.autoHideProgress === 0 && watch().container.islandState === "normal", "slid away after the volume display");
                test.midSlideArmed = true;
                notify(0);
                checkJump("slid away, a notification");
            }],
            [600, () => {
                check(test.midSlideChecks === 2 && island.autoHideProgress === 1, "the notification: checked while it slid in, then in");
                startMorph("slid in and seen, expanding the notification", toggleExpansion);
            }],
            [400, () => {
                checkMorph();
                forget(7);
            }],
            [1500, () => {
                check(island.autoHideProgress === 0 && watch().container.islandState === "normal", "slid away after the notification");
                island.toggleControlCenterWindow();
            }],
            [400, () => {
                check(island.autoHideProgress === 1, "the control center shows");
                test.volumeArmed = true;
                island.toggleControlCenterWindow();
            }],
            [500, () => check(test.volumeCame, "a volume display came as the control center slid away")],
        ],
        // A panel the user opened shows no popup; a notification goes to the list. One that slid away does.
        "panels": test.userPanels.map(([state, open]) => [150, () => {
            island[open]();
            check(watch().container.islandState === state, open + " opens " + state);
            checkNoPopup(state, state);
        }]).concat([
            [150, () => {
                // Else the critical one, held behind the panels from the file shelf on, shows as the HUD closes.
                forget(9);
                island.togglePrivacyHudWindow();
                check(watch().container.transientSlideOut, "the privacy HUD closed: it slides away");
                check(notify(0), "a panel sliding away: presenting the notification reports a popup");
                check(watch().container.islandState === "notification" && watch().container.notificationLayerVisible,
                    "a panel sliding away: the notification shows");
                forget(7);
            }],
            [2000, () => {
                check(island.autoHideProgress === 0 && watch().container.islandState === "normal", "slid away at rest");
                island.toggleStandalonePowerDetail();
            }],
            [500, () => {
                check(island.powerDetailStandalone && island.powerConnectivityDetailOpen, "the battery popup opens");
                checkNoPopup("the battery popup", "normal");
                check(island.powerConnectivityDetailOpen, "the battery popup stays open");
                // A notice merged into a newer one with the same text no longer counts as unread.
                const notice = { appName: "Timer", summary: "Time is up!", body: "Done", urgency: 1 };
                present(Object.assign({ id: -41 }, notice), "history");
                present(Object.assign({ id: -42 }, notice), "history");
                check(droppedRows.indexOf(-41) !== -1, "a merged notice is no longer unread");
                check(droppedRows.indexOf(-42) === -1, "the notice it merged into stays unread");
                // As shell.qml: a notification that reaches the list is unread until the list shows it.
                island.shellRootController = {
                    unread: [],
                    setNotificationUnread(id, unread) {
                        this.unread = this.unread.filter(other => other !== id).concat(unread ? [id] : []);
                    },
                    markNotificationsRead() { this.unread = []; }
                };
                island.shellRootController.setNotificationUnread(5, true);
                island.toggleNotificationCenterWindow();
                check(island.shellRootController.unread.length === 0, "opening the notification list reads what is in it");
                notify(0);
                island.shellRootController.setNotificationUnread(7, true);
                island.toggleNotificationCenterWindow();
            }],
            [500, () => {
                check(watch().container.islandState === "normal", "the notification list closed");
                check(island.shellRootController.unread.length === 0, "a row that arrived in the open list is read once it closes");
                island.toggleNotificationCenterWindow();
            }],
            [150, () => {
                island.toggleNotificationCenterWindow();
                check(watch().container.transientSlideOut, "the notification list slides away");
                present({ id: 11, appName: "Test", summary: "Quiet", body: "" }, "history");
                island.shellRootController.setNotificationUnread(11, true);
            }],
            [500, () => {
                check(island.shellRootController.unread.indexOf(11) !== -1, "a row that arrived as the list slid away stays unread");
                island.toggleControlCenterWindow();
                notifyCritical(0);
                island.shellRootController.setNotificationUnread(9, true);
                island.toggleControlCenterWindow();
            }],
            [500, () => {
                check(popupIs(9, "Low tide"), "the control center closed: the critical notification that came behind it shows");
                check(island.shellRootController.unread.indexOf(9) !== -1, "a row that arrived behind the control center stays unread");
            }],
        ]),
        "wifi-password": [
            [50, () => island.toggleControlCenterWindow()],
            [300, () => {
                const center = island.controlCenterRef;
                WifiController.passwordRequested("Home");
                check(center.wifiPendingPasswordSsid === "", "no password field with the Wi-Fi panel closed");
                center.setConnectivityPanelOpen("wifi", true);
                WifiController.passwordRequested("Home");
                check(center.wifiPendingPasswordSsid === "Home", "a wrong password opens the field of the Wi-Fi panel");
                WifiController.passwordRequested("Guest");
                check(center.wifiPendingPasswordSsid === "Home", "an open field stays with its network");
            }],
        ],
        // The popup and the volume display last their time on the wall clock, whenever the Timer fires.
        "wall-clock": [
            [300, () => notify(2000)],
            [500, () => fireAutoHideEarly()],
            [1400, () => check(watch().container.islandState === "notification", "the popup: still up at 1900 ms")],
            [400, () => {
                check(watch().container.islandState !== "notification", "the popup: gone by 2300 ms");
                volume();
            }],
            [300, () => fireAutoHideEarly()],
            [800, () => check(watch().container.islandState === "split", "the volume display: still up at 1100 ms")],
            [400, () => check(watch().container.islandState !== "split", "the volume display: gone by 1500 ms")],
        ],
        // In sight a change morphs.
        "from-visible": [
            [300, () => {
                startMorph("in sight, a notification", () => notify(0));
                check(capsule().opacity === 1, "in sight, a notification: opaque");
            }],
            [400, () => {
                checkMorph();
                // As a late frame callback while the notification is drawn on Overlay.
                check(layer() === WlrLayer.Overlay, "a notification: Overlay");
                remap().exposed = false;
                startMorph("drawn on Overlay, not exposed, the next notification", () => notifyLonger(0));
                check(capsule().opacity === 1, "drawn on Overlay, not exposed, the next notification: opaque");
            }],
            [400, () => {
                checkMorph();
                remap().exposed = true;
                // Both: a replaced popup may come back.
                forget(8);
                forget(7);
            }],
            [400, () => {
                check(capsuleAtTargetSize() && layer() === WlrLayer.Top, "at rest again, on Top");
                remap().exposed = false;
                notify(0);
            }],
            [100, () => startFade("exposed, then dismissed while it fades in", () => remap().exposed = true)],
            [60, () => {
                const before = capsule().opacity;
                forget(7);
                check(capsule().opacity === before, "dismissed while it fades in: no jump in opacity, " + before + " then " + capsule().opacity);
            }],
            [400, () => checkFade()],
        ],
        // A volume key over a popup: the volume display, then the same popup with what was left of its time.
        "osd-over-popup": [
            [300, () => {
                record();
                notify(6000);
                test.notifiedAt = Date.now();
            }],
            [1000, () => {
                volume();
                test.volumeAt = Date.now();
                check(watch().container.islandState === "split", "a volume key over a popup: the volume display at once");
                check(watch().container.notificationId === 7 && watch().container.notificationSummary === "Hello",
                    "the volume display over the popup: the popup's id and summary kept");
            }],
            [1500, () => {
                check(popupIs(7, "Hello"), "the volume display ended: the same popup back");
                check(statesSince(0) === "notification split notification",
                    "popup, volume display, popup, nothing between: " + statesSince(0));
            }],
            [4400, () => check(popupIs(7, "Hello"), "the popup back: still up at +" + (Date.now() - test.notifiedAt) + " ms")],
            [800, () => {
                check(watch().container.islandState === "normal" && statesSince(0) === "notification split notification normal",
                    "the popup back: gone by +" + (Date.now() - test.notifiedAt) + " ms, " + statesSince(0));
                const changes = test.recording.changes;
                const lasted = changes[3].at - changes[2].at;
                const left = 6000 - (test.volumeAt - test.notifiedAt);
                check(lasted >= left - 20 && lasted < left + 400,
                    "the popup back: up for what was left of its 6000 ms, " + left + " ms, not " + lasted + " ms");
                notify(0);
                watch().container.showTransientCapsule(batteryState().statusIcon("charging"), -1);
                check(popupIs(7, "Hello"), "a charging display over a popup: dropped, the popup stays");
                forget(7);
                cover(true);
            }],
            [300, () => notify(0)],
            [400, () => {
                check(shown() && island.autoHideProgress === 1, "covered: the popup shows");
                // As its timeout does.
                watch().container.smartRestoreState();
                check(watch().container.transientSlideOut, "covered, the popup ended: it slides away");
                test.mark = test.recording.changes.length;
                volume();
                check(watch().container.islandState === "split" && !watch().container.transientSlideOut,
                    "a volume key as the popup slides away: the volume display");
            }],
            [1800, () => {
                check(watch().container.islandState === "normal" && statesSince(test.mark) === "split normal",
                    "the volume display over a popup that slid away ended: nothing came back, " + statesSince(test.mark));
                cover(false);
            }],
        ],
        // Another popup, the held popup's removal, a panel or the clock ends the hold; each after a popup that came
        // back after two volume keys.
        "osd-over-popup-cancels": [
            [300, () => {
                record();
                notify(0);
                volume();
                check(watch().container.islandState === "split", "a volume key over a popup: the volume display");
            }],
            [700, () => volume()],
            [1000, () => check(watch().container.islandState === "split",
                "a second volume key: the volume display lasts 1250 ms from it, up at 1700 ms from the first")],
            [500, () => {
                check(popupIs(7, "Hello") && statesSince(0) === "notification split notification",
                    "the volume display over a popup ended: the popup back, " + statesSince(0));
                volume();
            }],
            [100, () => {
                notifyLonger(0);
                check(popupIs(8, "Hello again"), "another popup during the volume display: shows at once");
                test.mark = test.recording.changes.length;
            }],
            [1500, () => {
                check(popupIs(8, "Hello again") && statesSince(test.mark) === "",
                    "the other popup stays after the volume display's time: " + statesSince(test.mark));
                forget(8);
                check(watch().container.islandState === "normal", "the other popup dismissed: the held one does not come back");
                notify(0);
                volume();
                forget(7);
                check(watch().container.islandState === "split", "the held popup removed: the volume display stays");
                test.mark = test.recording.changes.length;
            }],
            [1500, () => {
                check(watch().container.islandState === "normal" && statesSince(test.mark) === "normal",
                    "the volume display over a removed popup ended: at rest, nothing came back, " + statesSince(test.mark));
                notify(0);
                volume();
                island.toggleControlCenterWindow();
                check(watch().container.islandState === "control_center", "the control center during the volume display: opens");
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
            }],
            [500, () => {
                check(watch().container.islandState === "normal" && statesSince(test.mark) === "normal",
                    "the control center closed: at rest, nothing came back, " + statesSince(test.mark));
                notify(0);
                volume();
                island.showClockWindow();
                check(watch().container.islandState === "normal", "the clock during the volume display: at rest");
                volume();
                test.mark = test.recording.changes.length;
            }],
            [1500, () => check(watch().container.islandState === "normal" && statesSince(test.mark) === "normal",
                "a volume key from rest after the clock ended: nothing came back, " + statesSince(test.mark))],
        ],
        // A critical popup comes back and stays; a click, an update or a notification for the list during the display.
        "osd-over-popup-critical": [
            [300, () => {
                record();
                notifyCritical();
                volume();
                check(watch().container.islandState === "split", "a volume key over a critical popup: the volume display");
            }],
            [1500, () => check(popupIs(9, "Low tide"), "the volume display ended: the critical popup back")],
            [3000, () => {
                check(popupIs(9, "Low tide"), "the critical popup back: still up 3 s later");
                volume();
                check(island.userConfig.dynamicIslandPrimaryAction === "toggleControlCenter", "the default click action");
                clickOsd(island.userConfig.dynamicIslandPrimaryAction);
                check(watch().container.islandState === "control_center",
                    "a click on the volume display over a held critical popup: the control center");
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
            }],
            [500, () => {
                check(popupIs(9, "Low tide") && statesSince(test.mark) === "notification" && !findAutoHideTimer().running,
                    "the control center opened by the click closed: the critical popup back, no timer, " + statesSince(test.mark));
                check(historyHas(9), "the critical notification stays in the list");
                notifyCritical();
                volume();
                clickOsd("restoreRestingCapsule");
                check(popupIs(9, "Low tide"), "a click on the volume display, set to go back to rest: the critical popup back");
            }],
            [2500, () => {
                check(popupIs(9, "Low tide"), "the critical popup back after the click: still up 2.5 s later");
                forget(9);
                notify(0);
                volume();
                test.volumeAt = Date.now();
                test.mark = test.recording.changes.length;
            }],
            [600, () => {
                present({ id: 7, appName: "Test", summary: "Hello, updated", body: "", expireTimeoutMs: 0 }, "update");
                check(watch().container.islandState === "split", "an update of the held popup: the volume display stays");
            }],
            [900, () => {
                check(popupIs(7, "Hello, updated"), "the volume display ended: the held popup back with its update");
                const lasted = test.recording.changes[test.mark].at - test.volumeAt;
                check(lasted >= 1240 && lasted < 1550, "an update of the held popup: the volume display still lasts 1250 ms, " + lasted);
                volume();
                present({ id: 12, appName: "Test", summary: "Quiet", body: "" }, "history");
                check(watch().container.islandState === "split", "a notification for the list during the volume display: the display stays");
            }],
            [1500, () => check(popupIs(7, "Hello, updated"), "the volume display ended: the held popup back after a notification for the list")],
        ],
        // An update of the held popup gives it its full time again, with the new content.
        "osd-over-popup-update": [
            [300, () => {
                record();
                notify(6000);
            }],
            [3000, () => {
                volume();
                present({ id: 7, appName: "Test", summary: "Hello, updated", body: "", expireTimeoutMs: 6000 }, "update");
                check(watch().container.islandState === "split", "an update of the held popup: the volume display stays");
            }],
            [1500, () => {
                check(popupIs(7, "Hello, updated") && statesSince(0) === "notification split notification",
                    "the volume display ended: the held popup back with its update, " + statesSince(0));
                test.volumeAt = test.recording.changes[2].at;
            }],
            // 3000 ms were left when the display came; its full 6000 ms from the return instead.
            [4250, () => check(popupIs(7, "Hello, updated"),
                "an update of the held popup: still up at return + " + (Date.now() - test.volumeAt) + " ms, past the 3000 ms left")],
            [2100, () => check(watch().container.islandState === "normal" && statesSince(0) === "notification split notification normal",
                "an update of the held popup: gone by return + " + (Date.now() - test.volumeAt) + " ms, " + statesSince(0))],
        ],
        // Mute and brightness displays hold the popup too.
        "osd-over-popup-icons": [
            [300, () => {
                record();
                notify(0);
                watch().container.showTransientCapsule(batteryState().muteStatusIcon, -1);
                check(watch().container.islandState === "split", "a mute key over a popup: the display");
            }],
            [1500, () => {
                check(popupIs(7, "Hello") && statesSince(0) === "notification split notification",
                    "the mute display ended: the same popup back, " + statesSince(0));
                watch().container.showTransientCapsule(batteryState().brightnessStatusIcon(0.5), 0.5);
                check(watch().container.islandState === "split", "a brightness key over a popup: the display");
            }],
            [1500, () => check(popupIs(7, "Hello") && statesSince(0) === "notification split notification split notification",
                "the brightness display ended: the same popup back, " + statesSince(0))],
        ],
        // An expanded popup has no timer: it comes back expanded and stays.
        "osd-over-popup-expanded": [
            [300, () => {
                record();
                notify(2000);
                toggleExpansion();
                check(watch().container.notificationExpanded, "the popup expanded");
            }],
            [500, () => {
                volume();
                check(watch().container.islandState === "split", "a volume key over an expanded popup: the volume display");
            }],
            [1500, () => {
                check(popupIs(7, "Hello") && watch().container.notificationExpanded,
                    "the volume display ended: the same popup back, expanded");
            }],
            [4000, () => check(popupIs(7, "Hello") && watch().container.notificationExpanded && statesSince(0) === "notification split notification",
                "the expanded popup back: still up and expanded 4 s later, well past its 2000 ms, " + statesSince(0))],
        ],
        // Always: popup, volume display and popup again keep the island in and the space reserved.
        "osd-over-popup-always": [
            [300, () => {
                check(!shown(), "always: hidden at start");
                notify(0);
            }],
            [400, () => {
                check(island.autoHideProgress === 1 && island.exclusiveZoneTargetActive, "always, a popup: slid in, space reserved");
                record();
                volume();
                check(watch().container.islandState === "split", "always, a volume key over a popup: the volume display");
            }],
            [1500, () => {
                check(popupIs(7, "Hello"), "always, the volume display ended: the popup back");
                check(!test.recording.slidOut, "always, popup, volume display, popup: never slid away");
                check(test.recording.lowestProgress === 1,
                    "always, popup, volume display, popup: slid in throughout, at least " + test.recording.lowestProgress);
                check(island.exclusiveZoneTargetActive && test.recording.zone.every(active => active),
                    "always, popup, volume display, popup: the space reserved throughout, " + test.recording.zone);
                forget(7);
            }],
            [500, () => check(!shown() && !island.exclusiveZoneTargetActive, "always, the popup dismissed: slid away, no space reserved")],
        ],
        // Not exposed, as under a fullscreen window: the popup back after the volume display takes its size and
        // content at once, as the popup did.
        "osd-over-popup-hidden": [
            [300, () => {
                record();
                remap().exposed = false;
                notify(0);
                checkJump("not exposed, a popup");
                check(capsule().opacity === 0, "not exposed, a popup: transparent");
            }],
            [100, () => {
                volume();
                check(watch().container.islandState === "split", "not exposed, a volume key over the popup: the volume display");
                checkJump("not exposed, the volume display over the popup");
                check(capsule().opacity === 0, "not exposed, the volume display over the popup: transparent");
            }],
            [200, () => {
                // As its timeout does.
                watch().container.smartRestoreState();
                check(statesSince(0) === "notification split notification",
                    "not exposed, popup, volume display, popup, nothing between: " + statesSince(0));
                check(popupIs(7, "Hello"), "not exposed, the popup back: the same id and summary");
                checkJump("not exposed, the popup back");
                check(capsule().opacity === 0, "not exposed, the popup back: transparent");
            }],
            [100, () => {
                checkJump("not exposed, the popup back 100 ms later");
                check(capsule().opacity === 0, "not exposed, the popup back 100 ms later: still transparent");
                volume();
            }],
            // The volume display's own timer this time.
            [1500, () => {
                check(popupIs(7, "Hello") && statesSince(0) === "notification split notification split notification",
                    "not exposed, the volume display ended on its timer: the popup back, " + statesSince(0));
                checkJump("not exposed, the popup back on the timer");
                check(capsule().opacity === 0, "not exposed, the popup back on the timer: transparent");
                startFade("exposed", () => remap().exposed = true);
            }],
            [400, () => {
                checkFade();
                check(capsuleAtTargetSize(), "exposed: the popup at its size");
                forget(7);
            }],
        ],
        // Dictation shows at once over a popup, which comes back once after it with what was left of its time.
        // Dictation from rest brings nothing back; a panel keeps dictation back until it closes.
        "dictation-over-popup": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                notify(4000);
            }],
            [1000, () => {
                startDictation();
                check(dictationShows(), "dictation over a popup: the dictation capsule at once");
                check(watch().container.notificationId === 7 && watch().container.notificationSummary === "Hello",
                    "dictation over the popup: the popup's id and summary kept");
            }],
            // Past the popup's own 4000 ms.
            [3800, () => {
                check(dictationShows(), "dictation past the popup's 4000 ms: the dictation capsule stays");
                endDictation();
                check(popupIs(7, "Hello"), "dictation ended: the same popup back at once");
                check(statesSince(0) === "notification split notification",
                    "popup, dictation, popup, nothing between: " + statesSince(0));
            }],
            [2600, () => check(popupIs(7, "Hello"), "the popup back: still up 2600 ms later")],
            [800, () => {
                check(watch().container.islandState === "normal" && statesSince(0) === "notification split notification normal",
                    "the popup back: gone after what was left of its time, " + statesSince(0));
                const changes = test.recording.changes;
                const lasted = changes[3].at - changes[2].at;
                const left = 4000 - (changes[1].at - changes[0].at);
                check(lasted >= left - 20 && lasted < left + 400,
                    "the popup back: up for what was left of its 4000 ms, " + left + " ms, not " + lasted + " ms");
                startDictation();
                check(dictationShows(), "dictation from rest: the dictation capsule");
            }],
            [500, () => endDictation()],
            [500, () => {
                check(watch().container.islandState === "normal"
                    && statesSince(0) === "notification split notification normal split normal",
                    "dictation from rest ended: nothing came back, " + statesSince(0));
                island.toggleControlCenterWindow();
                startDictation();
                check(watch().container.islandState === "control_center", "dictation starts with a panel open: the panel stays");
                island.toggleControlCenterWindow();
                check(dictationShows(), "the panel closed during dictation: the dictation capsule");
                endDictation();
            }],
            [500, () => check(watch().container.islandState === "normal", "dictation ended after the panel: at rest")],
        ],
        // A notification during dictation waits and shows after it with its full time; of two only the last, none
        // once removed. A flotsam notice and a critical one wait too; the critical one stays after.
        "dictation-arrival": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                startDictation();
                check(notify(3000) === false, "a notification during dictation reports no popup");
                check(dictationShows() && !watch().container.notificationLayerVisible,
                    "a notification during dictation: the dictation capsule stays, no popup");
                check(historyHas(7), "a notification during dictation: in the list");
            }],
            [2000, () => {
                check(dictationShows(), "dictation 2 s after the notification: the dictation capsule stays");
                endDictation();
                check(popupIs(7, "Hello") && statesSince(0) === "split notification",
                    "dictation ended: the notification that came during it shows, " + statesSince(0));
            }],
            // Its full 3000 ms from the return, not from its arrival 2 s before.
            [2600, () => check(popupIs(7, "Hello"), "the notification after dictation: still up 2600 ms after the return")],
            [800, () => {
                check(watch().container.islandState === "normal" && statesSince(0) === "split notification normal",
                    "the notification after dictation: gone after its 3000 ms, " + statesSince(0));
                const changes = test.recording.changes;
                const lasted = changes[2].at - changes[1].at;
                check(lasted >= 2980 && lasted < 3400, "the notification after dictation: up for its full 3000 ms, not " + lasted + " ms");
                startDictation();
                notify(0);
                notifyLonger(0);
            }],
            [300, () => {
                test.mark = test.recording.changes.length;
                endDictation();
                check(popupIs(8, "Hello again"), "two notifications during dictation: the newest shows after it");
                forget(8);
                check(watch().container.islandState === "normal" && statesSince(test.mark) === "notification normal",
                    "the newest dismissed: the older one does not show, " + statesSince(test.mark));
                check(historyHas(7), "the older notification in the list");
                startDictation();
                notify(0);
                forget(7);
                test.mark = test.recording.changes.length;
            }],
            [300, () => {
                endDictation();
                check(watch().container.islandState === "normal" && statesSince(test.mark) === "normal",
                    "a notification removed during dictation: nothing shows after it, " + statesSince(test.mark));
                startDictation();
                check(present({ id: -3, appName: "Flotsam", summary: "Screenshot saved", body: "" }, "popup") === false,
                    "a flotsam notice during dictation reports no popup");
                check(notifyCritical() === false, "a critical notification during dictation reports no popup");
                present({ id: 12, appName: "Test", summary: "Quiet", body: "" }, "history");
                check(dictationShows(), "a notice, a critical notification and one for the list during dictation: the dictation capsule stays");
            }],
            [300, () => {
                endDictation();
                check(popupIs(9, "Low tide"), "dictation ended: the critical notification shows, not the one for the list");
            }],
            [3000, () => {
                check(popupIs(9, "Low tide"), "the critical notification after dictation: still up 3 s later");
                check(!findAutoHideTimer().running, "the critical notification after dictation: no auto-hide timer running");
            }],
        ],
        // Dictation that ends with a failed outcome (idle at once, no grace, no result) gives the popup back, also
        // the one that came during it (the second scenario).
        "dictation-failed-end": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                notify(4000);
            }],
            [500, () => {
                startDictation();
                check(dictationShows(), "dictation over a popup: the dictation capsule");
            }],
            [500, () => {
                failDictation();
                check(popupIs(7, "Hello"), "dictation ended with a failed outcome: the same popup back, " + statesSince(0));
                check(!dictationShows(), "dictation ended with a failed outcome: not the dictation capsule");
            }],
        ],
        "dictation-failed-end-arrival": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                startDictation();
                check(notify(0) === false, "a notification during dictation reports no popup");
            }],
            [500, () => {
                failDictation();
                check(popupIs(7, "Hello"), "a notification that came during dictation, a failed outcome: it shows, " + statesSince(0));
                check(!dictationShows(), "a notification that came during dictation, a failed outcome: not the dictation capsule");
            }],
        ],
        // Dictation that ends with a result: the capsule stays for the result's flash, the popup comes back after it.
        "dictation-result-flash": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                notify(0);
            }],
            [500, () => {
                startDictation();
                endDictationWithResult();
                check(dictationShows(), "dictation ended with a result: the capsule for the flash");
            }],
            [1000, () => {
                check(dictationShows() && !watch().container.notificationLayerVisible,
                    "during the result flash: the dictation capsule, no popup");
                dictation.dictationResult = null;
                check(popupIs(7, "Hello"), "the result flash over: the popup back, " + statesSince(0));
                check(!dictationShows(), "the result flash over: not the dictation capsule");
            }],
        ],
        // A held critical popup keeps its slot against a normal arrival; a critical arrival takes a held normal one.
        "dictation-critical-slot": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                notifyCritical();
            }],
            [300, () => {
                startDictation();
                check(dictationShows(), "dictation over a critical popup: the dictation capsule");
                check(notify(3000) === false, "a normal notification during dictation over a held critical one reports no popup");
                check(historyHas(7), "that normal notification is in the list");
                endDictation();
                check(popupIs(9, "Low tide"), "dictation ended: the critical popup back, not the normal one, " + statesSince(0));
                check(!findAutoHideTimer().running, "the critical popup back: no auto-hide timer running");
                forget(9);
                notify(5000);
            }],
            [300, () => {
                startDictation();
                check(dictationShows(), "dictation over a normal popup: the dictation capsule");
                notifyCritical();
                endDictation();
                check(popupIs(9, "Low tide"), "a critical notification over a held normal popup: it takes the slot, " + statesSince(0));
            }],
        ],
        // A volume display over dictation lasts 1250 ms and goes back to dictation; a notification during it shows
        // after dictation. A display that ends in the grace leaves the dictation capsule until the grace ends.
        "dictation-osd": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                startDictation();
            }],
            [300, () => {
                volume();
                test.volumeAt = Date.now();
                const container = watch().container;
                check(container.islandState === "split" && !container.dictationMode, "a volume key during dictation: the volume display");
                check(notify(0) === false, "a notification during the volume display over dictation reports no popup");
                check(container.islandState === "split" && !container.dictationMode && !container.notificationLayerVisible,
                    "a notification during the volume display over dictation: the display stays, no popup");
            }],
            [1000, () => check(watch().container.islandState === "split" && !watch().container.dictationMode,
                "the volume display over dictation: still up at 1000 ms")],
            [500, () => {
                check(dictationShows() && !watch().container.notificationLayerVisible,
                    "the volume display over dictation ended: dictation back, no popup");
                const back = test.recording.modes.find(mode => mode.dictation && mode.at >= test.volumeAt);
                const lasted = back ? back.at - test.volumeAt : -1;
                check(lasted >= 1240 && lasted < 1550, "the volume display over dictation lasts 1250 ms, " + lasted);
            }],
            [500, () => {
                endDictation();
                check(popupIs(7, "Hello") && statesSince(0) === "split notification",
                    "dictation ended: the popup that came during the volume display, " + statesSince(0));
                test.mark = test.recording.changes.length;
                startDictation();
                check(dictationShows(), "dictation over the popup: the dictation capsule");
                volume();
            }],
            [1500, () => {
                check(dictationShows(), "popup, dictation, volume display ended: dictation back, not the popup, " + statesSince(test.mark));
                volume();
                idleIntoGrace();
                check(watch().container.islandState === "split" && !watch().container.dictationMode,
                    "voxtype idle during the volume display: the display stays");
            }],
            [1500, () => {
                check(dictationShows(),
                    "the volume display ended in the grace: the dictation capsule, not the popup yet, " + statesSince(test.mark));
                endGrace();
                check(popupIs(7, "Hello") && statesSince(test.mark) === "split notification",
                    "the grace ended: the popup back, " + statesSince(test.mark));
            }],
        ],
        // The clock during dictation: a notification shows as a popup, its end goes back to dictation, and it does
        // not come back after dictation.
        "dictation-clock": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                notify(0);
                startDictation();
                check(dictationShows(), "dictation over a popup: the dictation capsule");
            }],
            [300, () => {
                endDictation();
                check(popupIs(7, "Hello"), "dictation ended: the popup back");
                forget(7);
                startDictation();
                island.showClockWindow();
                check(watch().container.islandState === "normal", "the clock during dictation: at rest");
                test.mark = test.recording.changes.length;
                check(notify(1500) === true, "a notification with the clock shown during dictation reports a popup");
                check(popupIs(7, "Hello"), "a notification with the clock shown during dictation: the popup");
            }],
            [1800, () => {
                check(dictationShows() && statesSince(test.mark) === "notification split",
                    "the popup's time ended during dictation: dictation back, " + statesSince(test.mark));
                endDictation();
                check(watch().container.islandState === "normal" && statesSince(test.mark) === "notification split normal",
                    "dictation ended: the popup that ended during it does not come back, " + statesSince(test.mark));
            }],
            [500, () => check(watch().container.islandState === "normal" && statesSince(test.mark) === "notification split normal",
                "still at rest 500 ms later, " + statesSince(test.mark))],
        ],
        // Not exposed, as under a fullscreen window: dictation takes its size and content at once, from rest and over
        // a popup, and so does the popup back after it.
        "dictation-hidden": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                remap().exposed = false;
                startDictation();
                check(dictationShows(), "not exposed, dictation: the dictation capsule");
                checkJump("not exposed, dictation");
                check(capsule().opacity === 0, "not exposed, dictation: transparent");
            }],
            [100, () => {
                checkJump("not exposed, dictation 100 ms later");
                check(capsule().opacity === 0, "not exposed, dictation 100 ms later: still transparent");
                endDictation();
            }],
            [400, () => {
                check(capsuleAtTargetSize() && layer() === WlrLayer.Top, "at rest again, on Top");
                notify(0);
                checkJump("not exposed, a popup");
                check(capsule().opacity === 0, "not exposed, a popup: transparent");
                test.mark = test.recording.changes.length;
            }],
            [100, () => {
                startDictation();
                check(dictationShows(), "not exposed, dictation over a popup: the dictation capsule at once");
                checkJump("not exposed, dictation over a popup");
                check(capsule().opacity === 0, "not exposed, dictation over a popup: transparent");
            }],
            [200, () => {
                endDictation();
                check(popupIs(7, "Hello") && statesSince(test.mark) === "split notification",
                    "not exposed, dictation ended: the popup back, " + statesSince(test.mark));
                checkJump("not exposed, the popup back after dictation");
                check(capsule().opacity === 0, "not exposed, the popup back after dictation: transparent");
                startFade("exposed", () => remap().exposed = true);
            }],
            [400, () => {
                checkFade();
                check(capsuleAtTargetSize(), "exposed: the popup at its size");
                forget(7);
            }],
        ],
        // A critical notification behind a panel shows as the panel closes and stays: the newest of two, also when a
        // normal one arrives after it. A normal one alone shows nothing after.
        "critical-behind-panel": [
            [300, () => {
                record();
                island.toggleControlCenterWindow();
                check(notifyUrgent(9, "Low tide") === false, "a critical notification behind the control center reports no popup");
                const container = watch().container;
                check(container.islandState === "control_center" && !container.notificationLayerVisible,
                    "a critical notification behind the control center: the control center stays, no popup");
                check(historyHas(9), "a critical notification behind the control center: in the list");
            }],
            [300, () => {
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkUrgentBack("the control center closed", 9, "Low tide");
                check(statesSince(test.mark) === "notification",
                    "the control center closed: straight to the popup, " + statesSince(test.mark));
            }],
            [3000, () => {
                checkUrgentBack("3 s after the control center closed", 9, "Low tide");
                forget(9);
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                notifyUrgent(10, "High tide");
                island.toggleControlCenterWindow();
                checkUrgentBack("two critical notifications behind the control center", 10, "High tide");
                test.mark = test.recording.changes.length;
                forget(10);
                checkNothingAfter("the newest of two dismissed, the older one");
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                check(notify(0) === false, "a normal notification behind the control center after a critical one reports no popup");
                island.toggleControlCenterWindow();
                checkUrgentBack("a critical, then a normal notification behind the control center", 9, "Low tide");
                forget(9);
                island.toggleControlCenterWindow();
                check(notify(0) === false, "a normal notification behind the control center reports no popup");
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkNothingAfter("a normal notification behind the control center");
            }],
            [500, () => checkNothingAfter("a normal notification behind the control center, 500 ms later")],
        ],
        // A normal notification with the same app, summary and body as the critical one behind the control center
        // gets its own row in the list; the critical one still shows as the panel closes.
        "critical-behind-panel-duplicate": [
            [300, () => {
                record();
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                check(present({ id: 10, appName: "Harbor", summary: "Low tide",
                    body: "Boats stay in", urgency: 1 }, "popup") === false, "a normal duplicate behind the control center reports no popup");
                check(sharedLog.count === 2 && historyHas(9) && historyHas(10),
                    "a critical notification and its normal duplicate: two rows in the list, " + sharedLog.count);
            }],
            [300, () => {
                island.toggleControlCenterWindow();
                checkUrgentBack("the control center closed after a normal duplicate", 9, "Low tide");
            }],
            // At rest, a normal notification and then a critical duplicate fold into one row: the critical one, counted twice.
            [300, () => {
                forget(9);
                forget(10);
                sharedLog.clear();
                present({ id: 11, appName: "Harbor", summary: "Low tide",
                    body: "Boats stay in", urgency: 1 }, "popup");
                notifyUrgent(12, "Low tide");
                const row = sharedLog.count === 1 ? sharedLog.get(0) : null;
                check(row !== null && row.id === 12 && row.urgency === 2 && row.count === 2,
                    "a normal notification, then a critical duplicate: one row, the critical one, counted twice; rows "
                    + sharedLog.count + (row ? ", id " + row.id + ", urgency " + row.urgency + ", count " + row.count : ""));
            }],
        ],
        // Panel to panel, and a show request for the open panel, keep the critical one with its text; it shows as the
        // last panel closes, also by its close request.
        "critical-behind-panel-switch": [
            [300, () => {
                record();
                island.toggleWeatherWindow();
                check(notifyUrgent(9, "Low tide") === false, "a critical notification behind the weather reports no popup");
                island.toggleCalendarWindow();
                const container = watch().container;
                check(container.islandState === "calendar" && !container.notificationLayerVisible,
                    "the calendar opens over the weather: no popup");
                test.mark = test.recording.changes.length;
            }],
            [300, () => {
                island.toggleCalendarWindow();
                checkUrgentBack("the weather, then the calendar, closed", 9, "Low tide");
                check(statesSince(test.mark) === "notification", "the calendar closed: straight to the popup, " + statesSince(test.mark));
                forget(9);
                island.toggleWeatherWindow();
                notifyUrgent(9, "Low tide");
                island.showWeatherWindow();
                check(watch().container.islandState === "weather", "the weather shown again: it stays");
            }],
            [300, () => {
                island.closeWeatherWindow();
                checkUrgentBack("the weather, shown again, closed by its close request", 9, "Low tide");
            }],
        ],
        // Always: the critical one shows where the panel would slide away, closed by a click outside, Escape or the
        // close request.
        "critical-behind-panel-closes": [
            [300, () => {
                check(!shown(), "always: hidden at start");
                record();
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
            }],
            [400, () => {
                check(shown(), "always: the control center shows");
                island.dismissOutsideClickPanel();
                checkUrgentBack("always, a click outside the control center", 9, "Low tide");
                check(shown() && !watch().container.transientSlideOut, "always, a click outside the control center: it does not slide away");
                forget(9);
            }],
            [1000, () => {
                check(!shown(), "always, the popup dismissed: slid away");
                island.toggleGlanceWindow();
                notifyUrgent(9, "Low tide");
            }],
            [400, () => {
                // As Escape does.
                watch().container.smartRestoreState();
                checkUrgentBack("always, Escape on the glance", 9, "Low tide");
                forget(9);
            }],
            [1000, () => {
                island.toggleClipboardWindow();
                notifyUrgent(9, "Low tide");
            }],
            [400, () => {
                island.closeClipboardWindow();
                checkUrgentBack("always, the clipboard's close request", 9, "Low tide");
            }],
        ],
        // Dismissed, closed by its app, opened from the list, the clock, the notification list itself, clear all, an
        // update to normal urgency: the critical one does not show after the panel. After one that does.
        "critical-behind-panel-cancels": [
            [300, () => {
                record();
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                island.toggleControlCenterWindow();
                checkUrgentBack("the control center closed", 9, "Low tide");
                forget(9);
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                island.shellRootController = { dismissNotification: forget };
                island.dismissNotification(9);
                check(!historyHas(9), "dismissed from the list during the control center: gone from the list");
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkNothingAfter("dismissed from the list during the control center");
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                forget(9);
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkNothingAfter("closed by its app during the control center");
                island.shellRootController = null;
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                island.activateNotification(9, "default");
                check(historyHas(9), "opened from the list: still in the list until its app closes it");
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkNothingAfter("opened from the list during the control center");
                forget(9);
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                island.showClockWindow();
                check(watch().container.islandState === "normal", "the clock during the control center: at rest");
                test.mark = test.recording.changes.length;
            }],
            [500, () => {
                checkNothingAfter("the clock during the control center");
                island.toggleControlCenterWindow();
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkNothingAfter("the clock during the control center, then the control center again");
                island.toggleNotificationCenterWindow();
                check(notifyUrgent(10, "High tide") === false, "a critical notification in the open notification list reports no popup");
                test.mark = test.recording.changes.length;
                island.toggleNotificationCenterWindow();
                checkNothingAfter("a critical notification in the open notification list");
                island.toggleControlCenterWindow();
                check(present({ id: -5, appName: "Flotsam", summary: "Lock failed", body: "", urgency: 2 }, "popup") === false,
                    "an urgent flotsam notice behind the control center reports no popup");
                sharedLog.clear();
                island.clearNotificationPopup();
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkNothingAfter("an urgent flotsam notice behind the control center, then clear all");
                island.toggleControlCenterWindow();
                notifyUrgent(9, "Low tide");
                present(Object.assign(urgentRecord(9, "Low tide"), { urgency: 1 }), "update");
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkNothingAfter("updated to normal urgency during the control center");
            }],
            [500, () => checkNothingAfter("500 ms later")],
        ],
        // A critical popup on screen waits behind a panel opened over it and shows again as the panel closes. A
        // normal popup ends, and so does a critical one under the notification list, which shows it.
        "critical-behind-panel-onscreen": [
            [300, () => {
                record();
                check(notifyUrgent(9, "Low tide") === true, "a critical notification at rest reports a popup");
                island.toggleControlCenterWindow();
                const container = watch().container;
                check(container.islandState === "control_center" && !container.notificationLayerVisible,
                    "the control center over a critical popup: the control center, no popup");
                test.mark = test.recording.changes.length;
            }],
            [300, () => {
                island.toggleControlCenterWindow();
                checkUrgentBack("the control center opened over a critical popup, closed", 9, "Low tide");
                check(statesSince(test.mark) === "notification", "the control center closed: straight to the popup, " + statesSince(test.mark));
            }],
            [2000, () => {
                checkUrgentBack("2 s after the control center closed", 9, "Low tide");
                forget(9);
                notify(0);
                island.toggleControlCenterWindow();
                test.mark = test.recording.changes.length;
                island.toggleControlCenterWindow();
                checkNothingAfter("the control center opened over a normal popup");
                notifyUrgent(9, "Low tide");
                island.toggleNotificationCenterWindow();
                test.mark = test.recording.changes.length;
                island.toggleNotificationCenterWindow();
                checkNothingAfter("the notification list opened over a critical popup");
            }],
            [500, () => checkNothingAfter("500 ms later")],
        ],
        // A critical popup under the volume display, then a panel: it shows with its text as the panel closes.
        "critical-behind-panel-osd": [
            [300, () => {
                record();
                notifyUrgent(9, "Low tide");
                volume();
                check(watch().container.islandState === "split", "a volume key over a critical popup: the volume display");
                island.toggleControlCenterWindow();
                check(watch().container.islandState === "control_center", "the control center during the volume display: opens");
                test.mark = test.recording.changes.length;
            }],
            [1500, () => {
                check(watch().container.islandState === "control_center", "the control center stays past the volume display's time");
                island.toggleControlCenterWindow();
                checkUrgentBack("a critical popup, the volume display, the control center, closed", 9, "Low tide");
                check(statesSince(test.mark) === "notification", "the control center closed: straight to the popup, " + statesSince(test.mark));
            }],
            [2000, () => checkUrgentBack("2 s after the control center closed", 9, "Low tide")],
        ],
        // During dictation: a critical one that waited for dictation and then a panel, or one behind a panel opened
        // during dictation. Dictation first, the critical popup after it.
        "critical-behind-panel-dictation": [
            [300, () => {
                island.shellRootController = dictation;
                record();
                startDictation();
                check(notifyUrgent(9, "Low tide") === false, "a critical notification during dictation reports no popup");
                island.toggleControlCenterWindow();
                check(watch().container.islandState === "control_center", "the control center during dictation: opens");
            }],
            [300, () => {
                island.toggleControlCenterWindow();
                check(dictationShows(), "the control center closed during dictation: the dictation capsule");
                endDictation();
                checkUrgentBack("dictation ended after the control center", 9, "Low tide");
                forget(9);
                startDictation();
                island.toggleControlCenterWindow();
                check(notifyUrgent(10, "High tide") === false,
                    "a critical notification behind the control center during dictation reports no popup");
            }],
            [300, () => {
                island.toggleControlCenterWindow();
                check(dictationShows(), "the control center closed during dictation: the dictation capsule, not the popup");
                endDictation();
                checkUrgentBack("dictation ended", 10, "High tide");
            }],
        ],
        // The battery popup under the resting island: a critical one shows as it closes, a normal one does not; through a
        // volume display it shows once. The control center's battery popup, closed with it by the clock, returns nothing.
        "critical-behind-panel-battery": [
            [300, () => {
                record();
                island.toggleStandalonePowerDetail();
            }],
            [500, () => {
                check(island.powerDetailStandalone && island.powerConnectivityDetailOpen, "the battery popup opens");
                check(notifyUrgent(9, "Low tide") === false, "a critical notification behind the battery popup reports no popup");
                check(watch().container.islandState === "normal" && island.powerConnectivityDetailOpen,
                    "a critical notification behind the battery popup: at rest, the battery popup stays");
                island.dismissOutsideClickPanel();
                check(!island.powerConnectivityDetailOpen, "a click outside the battery popup: it closes");
                checkUrgentBack("the battery popup closed", 9, "Low tide");
                forget(9);
            }],
            [500, () => island.toggleStandalonePowerDetail()],
            [500, () => {
                check(island.powerConnectivityDetailOpen, "the battery popup opens again");
                check(notify(0) === false, "a normal notification behind the battery popup reports no popup");
                test.mark = test.recording.changes.length;
                island.toggleStandalonePowerDetail();
                check(!island.powerConnectivityDetailOpen, "the battery popup toggled closed");
            }],
            [500, () => {
                checkNothingAfter("a normal notification behind the battery popup");
                island.toggleStandalonePowerDetail();
            }],
            [500, () => {
                check(island.powerConnectivityDetailOpen, "the battery popup opens a third time");
                notifyUrgent(9, "Low tide");
                test.mark = test.recording.changes.length;
                volume();
                check(watch().container.islandState === "split" && !island.powerConnectivityDetailOpen,
                    "a volume key over the battery popup with a critical notification behind it: the volume display, the battery popup closed");
            }],
            [1500, () => {
                checkUrgentBack("the volume display over the battery popup ended", 9, "Low tide");
                check(statesSince(test.mark) === "split notification",
                    "the volume display over the battery popup ended: the critical popup once, " + statesSince(test.mark));
                forget(9);
                island.toggleControlCenterWindow();
                // As a click on the control center's battery section.
                controlCenter().toggleConnectivityOverlay("power");
                check(island.powerConnectivityDetailOpen && !island.powerDetailStandalone, "the control center's battery popup opens");
                check(notifyUrgent(9, "Low tide") === false, "a critical notification behind the control center's battery popup reports no popup");
                test.mark = test.recording.changes.length;
                island.showClockWindow();
                checkNothingAfter("the clock over the control center's battery popup");
                forget(9);
                checkNothingAfter("the clock over the control center's battery popup, then closed by its app");
            }],
            [500, () => checkNothingAfter("the clock over the control center's battery popup, 500 ms later")],
        ],
        // Two islands, the control center open on the first: the other shows the critical popup. Opened, closed by Escape
        // or acted on there, it does not show on the first as its control center closes.
        "critical-behind-panel-screens": [
            [300, () => {
                addSecondIsland();
                record();
                island.toggleControlCenterWindow();
            }],
            [300, () => {
                const otherContainer = Registry.watches[1].container;
                check(notifyUrgent(9, "Low tide") === true && !popupIs(9, "Low tide") && otherContainer.openState === "notification",
                    "the control center on the first island: the popup on the other only");
                island.toggleControlCenterWindow();
                checkUrgentBack("two islands, the control center closed", 9, "Low tide");
                for (const [what, handle] of popupCloses) {
                    forget(9);
                    island.toggleControlCenterWindow();
                    notifyUrgent(9, "Low tide");
                    check(watch().container.islandState === "control_center" && !watch().container.notificationLayerVisible
                        && otherContainer.openState === "notification",
                        what + " on the other island: before, the control center on the first, the popup on the other");
                    handle(popupLayer(otherContainer));
                    check(otherContainer.openState === "normal", what + " on the other island: its popup closes, " + otherContainer.openState);
                    test.mark = test.recording.changes.length;
                    island.toggleControlCenterWindow();
                    checkNothingAfter(what + " on the other island");
                }
            }],
        ],
        // A popup shown on two islands: closed by hand on one it closes on the other, also from under the volume
        // display; run out of time on one it stays on the other.
        "popup-two-islands": [
            [300, () => addSecondIsland()],
            [300, () => {
                const first = watch().container;
                const second = Registry.watches[1].container;
                for (const [what, handle] of popupCloses) {
                    notify(0);
                    check(first.openState === "notification" && second.openState === "notification", what + ": before, the popup on both islands");
                    handle(popupLayer(second));
                    check(first.openState === "normal" && second.openState === "normal", what + " on one island: closed on both, "
                        + first.openState + " and " + second.openState);
                }
                notify(0);
                volume();
                popupLayer(second).closeRequested();
            }],
            [1500, () => {
                const first = watch().container;
                const second = Registry.watches[1].container;
                check(first.openState === "normal", "closed on one island during the volume display on the other: not back after it");
                notify(500);
                check(second.toggleNotificationExpansionIfNeeded(), "the popup expands on the second island, which ends its timeout");
            }],
            [900, () => {
                const states = [watch(), Registry.watches[1]].map(other => other.container.openState);
                check(states.join() === "normal,notification", "the popup timed out on the first island: it stays on the second, " + states);
            }],
        ],
        // An action of the app's own runs, whatever its id.
        "popup-app-action": [
            [300, () => {
                const ran = [];
                island.shellRootController = {
                    invokeNotificationAction: (id, key) => ran.push(key),
                    dismissNotification: id => ran.push("nothing")
                };
                notify(0);
                popupLayer(watch().container).actionTriggered("dismiss");
                check(ran.join() === "dismiss", "the app's action dismiss: it gets " + ran);
            }],
        ],
        // The list and the timer are flotsam's: an island made later shows what came before it, and a timer outlives
        // the island it was started on.
        "island-made-later": [
            [300, () => {
                present({ id: 11, appName: "Test", summary: "Quiet", body: "A row in the list" }, "history");
                addSecondIsland();
                secondIsland.item.toggleNotificationCenterWindow();
            }],
            [400, () => {
                const second = Registry.watches[1].container;
                check(showsText(second, "Quiet"), "a notification from before the second island: in its list");
                secondIsland.item.showTimerWindow();
                timerPage(second).timerToggleRequested(0, 1);
                check(second.timerActive && second.timerRemainingSeconds === 60, "a timer started on the second island");
                secondIsland.active = false;
            }],
            [1500, () => {
                check(timerBubble(watch().container).visible, "the second island gone: the timer shows on the first");
                secondIsland.active = true;
                const again = secondIsland.item && Registry.watches[2].container;
                check(again.timerBubbleWanted && again.timerRemainingSeconds < 60,
                    "the second island made again: the timer went on, " + again.timerRemainingSeconds + " s left");
                island.toggleControlCenterWindow();
                // As a minute later.
                sharedTimer.deadlineMs = Date.now();
            }],
            [1500, () => {
                check(timerFinishes === 1, "the timer ended once, " + timerFinishes);
                check(Registry.watches[2].container.openState === "notification", "the timer ended: its notice on the second island");
                for (const other of [watch(), Registry.watches[2]])
                    check(!other.container.timerActive && !timerBubble(other.container).visible,
                        "the timer ended: no timer bubble beside " + other.container.openState);
            }],
        ],
        // Run with none of the machine's fonts; the glance has icons beside text, the clipboard a search field.
        "fonts": [
            [300, () => {
                const families = Qt.fontFamilies();
                check(families.indexOf("Symbols Nerd Font") !== -1 && families.indexOf("Inter") !== -1,
                    "Symbols Nerd Font and Inter loaded, the families are " + JSON.stringify(families));
                media().activePlayer = playing("A somewhat longer first track");
            }],
            [600, () => {
                check(watch().container.islandState === "normal" && resting().musicText !== "", "at rest with music");
                checkFonts("at rest with music", ["icon", "text"]);
                media().activePlayer = null;
                volume();
            }],
            [600, () => {
                check(watch().container.islandState === "split", "the volume display");
                checkFonts("the volume display", ["icon", "text"]);
                notify(0);
            }],
            [600, () => {
                check(popupIs(7, "Hello"), "a popup");
                checkFonts("a popup", ["icon", "text"]);
                forget(7);
                present({ id: 8, appName: "Claude Code", summary: "Your login code is 482913", body: "Valid for five minutes" }, "popup");
            }],
            [600, () => {
                check(popupIs(8, "Your login code is 482913"), "a popup with a code");
                checkFonts("a popup with a code", ["icon", "text"]);
                forget(8);
                island.toggleControlCenterWindow();
            }],
            [600, () => {
                check(watch().container.islandState === "control_center", "the control center");
                checkFonts("the control center", ["icon", "text"]);
                island.toggleControlCenterWindow();
                present({ id: 11, appName: "Test", summary: "Quiet", body: "A row in the list" }, "history");
                island.toggleNotificationCenterWindow();
            }],
            [600, () => {
                check(watch().container.islandState === "notification_center", "the notification list");
                checkFonts("the notification list", ["icon", "text"]);
                island.toggleNotificationCenterWindow();
                island.shellRootController = dictation;
                startDictation();
            }],
            [600, () => {
                check(dictationShows(), "dictation");
                checkFonts("dictation", ["icon", "text"]);
                endDictation();
                island.toggleGlanceWindow();
            }],
            [600, () => {
                check(watch().container.islandState === "glance", "the glance");
                checkFonts("the glance", ["icon", "text"]);
                island.toggleGlanceWindow();
                island.toggleClipboardWindow();
            }],
            [600, () => {
                check(watch().container.islandState === "clipboard", "the clipboard");
                checkFonts("the clipboard", ["text", "input"]);
            }],
        ],
    })

    FileView {
        id: config
        path: UserConfig.userConfigPath
        blockWrites: true
    }

    // Stands in for shell.qml's dictation, with notifying properties; the dictation scenarios make it the
    // island's shellRootController.
    QtObject {
        id: dictation
        property string dictationState: "idle"
        property var dictationResult: null
        property bool dictationGrace: false
        readonly property bool dictationShowing: dictationState !== "idle" || dictationResult !== null || dictationGrace
        property var dictationWaveform: new Array(32).fill(0)
        property int dictationWaveformSerial: 0
        property int dictationColumnMs: 94
        property real dictationStartedAtMs: 0
        property int dictationLimitSecs: 0
        property real dictationFinalSecs: 0
    }

    Component {
        id: fontProbe
        Text {}
    }

    NotificationLog {
        id: sharedLog
        onDisplaced: id => test.droppedRows.push(id)
    }

    IslandTimer {
        id: sharedTimer
        // As shell.qml.
        onFinished: {
            test.timerFinishes++;
            test.present({ id: -1, appName: "Timer", summary: "Time is up!", body: "" }, "popup");
        }
    }

    DynamicIslandWindow {
        id: island
        notificationLog: sharedLog
        islandTimer: sharedTimer
        // Unmapped, so its width stays what it is before Quickshell makes a window.
        screen: Quickshell.screens[0]
        visible: false
        Component.onCompleted: {
            test.zoneAtStart = exclusiveZone;
            test.progressAtStart = autoHideProgress;
        }
        onAutoHideProgressChanged: {
            test.progressChanges++;
            test.revealDuringSlideOut();
            test.volumeAfterSlideOut();
            test.checkMidSlide();
            if (test.recording)
                test.recording.lowestProgress = Math.min(test.recording.lowestProgress, autoHideProgress);
        }
        onExclusiveZoneTargetActiveChanged: {
            if (test.recording)
                test.recording.zone.push(exclusiveZoneTargetActive);
        }
    }

    // A second island, made after the first by the scenarios with two: its watch is Registry.watches[1].
    LazyLoader {
        id: secondIsland
        DynamicIslandWindow {
            notificationLog: sharedLog
            islandTimer: sharedTimer
            screen: Quickshell.screens[0]
            visible: false
        }
    }

    Connections {
        target: test.recording ? test.recording.container : null
        function onIslandStateChanged() { test.recording.changes.push({ state: test.recording.container.islandState, at: Date.now() }); }
        function onDictationModeChanged() { test.recording.modes.push({ dictation: test.recording.container.dictationMode, at: Date.now() }); }
        function onTransientSlideOutChanged() { test.recording.slidOut = test.recording.slidOut || test.recording.container.transientSlideOut; }
    }

    Connections {
        target: test.tracked
        function onDisplayedWidthChanged() { test.noteMorph(); }
        function onHeightChanged() { test.noteMorph(); }
        function onOpacityChanged() { test.noteFade(); }
    }

    Connections {
        target: island.WlrLayershell
        enabled: test.scenario.startsWith("layers")
        function onLayerChanged() { test.noteLayerChange(); }
    }

    Timer {
        running: true
        interval: test.scenarios[test.scenario][0][0]
        onTriggered: {
            const steps = test.scenarios[test.scenario];
            steps[test.step][1]();
            if (test.failed)
                return;
            test.step++;
            if (test.step === steps.length) {
                console.info("AUTOHIDE_TEST_PASS " + test.scenario + " " + test.checks);
                Qt.quit();
                return;
            }
            interval = steps[test.step][0];
            restart();
        }
    }
}
