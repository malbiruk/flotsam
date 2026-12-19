import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Wayland
import IslandBackend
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

    // The island's system state, whose battery capacity the harness sets over the machine's own.
    function batteryState() {
        const find = item => item.lyricsCavaActive !== undefined ? item
            : Array.from(item.children).reduce((found, child) => found || find(child), null);
        return find(watch().container);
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

    function notify(timeoutMs) {
        island.presentNotificationRecord({ id: 7, appName: "Test", summary: "Hello", body: "", expireTimeoutMs: timeoutMs }, "popup");
    }

    function volume() {
        watch().container.showTransientCapsule("\ueb75", 0.5);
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
                island.removeNotification(7);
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
                remap().remapping = true;
            }],
            [50, () => {
                check(layer() === WlrLayer.Overlay && island.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                    "a notification while remapping: no keyboard focus");
                remap().remapping = false;
            }],
            [50, () => {
                check(island.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand, "a notification, remapping over: on demand");
                island.removeNotification(7);
            }],
            [1300, () => {
                check(!remap().overlay, "the notification gone: overlay off");
                volume();
            }],
            [100, () => {
                check(remap().overlay, "the volume display again: overlay on");
                remap().remapping = true;
            }],
            [1500, () => {
                check(watch().container.islandState === "normal", "the volume display ended while remapping: at rest");
                check(layer() === WlrLayer.Overlay && island.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                    "at rest while remapping: Overlay, no keyboard focus");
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
    })

    FileView {
        id: config
        path: UserConfig.userConfigPath
        blockWrites: true
    }

    DynamicIslandWindow {
        id: island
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
        }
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
