#!/usr/bin/env python3
"""Drive the island's auto-hide through cover changes, with a stand-in for CoverWatch.

Requires a running Wayland session and Quickshell; shows no window. Run after building:
    python3 tests/auto_hide_states_tests.py build
"""

import json
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile

# A fontconfig with no fonts: what draws is the fonts flotsam loads.
EMPTY_FONTS = Path(__file__).resolve().parent / "empty-fonts.conf"

CASES = [
    ("smart", {}, {"COVER_SOURCE": "1"}),
    ("smart-stay", {"islandAutoHideKeepActivities": True, "islandBatteryMode": "never"}, {"COVER_SOURCE": "1"}),
    # The battery section alone holds the island: always shown, with a capacity the harness sets.
    ("smart-stay-battery", {"islandAutoHideKeepActivities": True, "islandBatteryMode": "always"}, {"COVER_SOURCE": "1"}),
    # A window in the middle of the top edge, the corners free.
    ("covered-at-start", {}, {"COVER_SOURCE": "1", "COVER_RECT": "-200,0,400,200"}),
    # Music playing as the island is made, as on a screen plugged in: a window over the music section only.
    ("music-at-start", {}, {"COVER_SOURCE": "1", "COVER_RECT": "-400,0,100,200", "MUSIC_PLAYING": "1"}),
    # The cover area keeps the widest music line the capsule drew in a track.
    ("music-title", {}, {}),
    ("no-source", {}, {}),
    ("always", {"islandAutoHideEnabled": True, "islandAutoHideKeepActivities": True, "islandBatteryMode": "never"}, {"COVER_SOURCE": "1"}),
    ("always-default", {"islandAutoHideEnabled": True}, {"COVER_SOURCE": "1"}),
    # The seconds tick only while the resting island is on screen.
    ("clock-in-sight", {"islandAutoHideEnabled": True, "clockSecondsEnabled": True}, {}),
    # The battery section alone holds the island, until a fullscreen window comes.
    ("always-battery", {"islandAutoHideEnabled": True, "islandAutoHideKeepActivities": True, "islandBatteryMode": "always"}, {"COVER_SOURCE": "1"}),
    # The mode changes from When covered to Always while a fullscreen window is reported.
    ("mode-change-fullscreen", {"islandAutoHideKeepActivities": True, "islandBatteryMode": "never"}, {"COVER_SOURCE": "1"}),
    # A guard: without a source CoverWatch never reads fullscreen (update() returns first), so Stay holds.
    ("always-no-source", {"islandAutoHideEnabled": True, "islandAutoHideKeepActivities": True, "islandBatteryMode": "never"}, {}),
    ("always-disabled", {"islandAutoHideEnabled": True}, {"COVER_SOURCE": "1"}),
    ("never", {"islandAutoHideEnabled": False}, {"COVER_SOURCE": "1"}),
    # The island's layer: popups collapse in Never and slide away in Always.
    ("layers", {"islandAutoHideEnabled": False}, {}),
    ("layers-slide", {"islandAutoHideEnabled": True}, {}),
    ("layers-reveal", {"islandAutoHideEnabled": True}, {}),
    # The re-map element's inputs, and the layer and keyboard while remapping, with a stand-in for it.
    ("remap", {"islandAutoHideEnabled": False}, {}),
    # A display that starts out of sight takes its size at once: not exposed, slid away; in sight it morphs.
    ("from-hidden-remap", {"islandAutoHideEnabled": False}, {}),
    ("from-hidden-race", {"islandAutoHideEnabled": False}, {}),
    ("from-hidden-remapping", {"islandAutoHideEnabled": False}, {}),
    ("from-hidden-music", {"islandAutoHideEnabled": False}, {}),
    ("from-hidden-slid", {"islandAutoHideEnabled": True}, {}),
    ("from-visible", {"islandAutoHideEnabled": False}, {}),
    ("panels", {"islandAutoHideEnabled": True}, {}),
    ("wifi-password", {"islandAutoHideEnabled": False}, {}),
    # The Timer firing early: the popup and the volume display still last their time.
    ("wall-clock", {"islandAutoHideEnabled": False}, {}),
    # A popup under the volume display comes back after it: timed, ended early, critical, in Always, not exposed.
    ("osd-over-popup", {}, {"COVER_SOURCE": "1"}),
    ("osd-over-popup-cancels", {}, {"COVER_SOURCE": "1"}),
    ("osd-over-popup-critical", {"islandAutoHideEnabled": False}, {}),
    ("osd-over-popup-update", {"islandAutoHideEnabled": False}, {}),
    ("osd-over-popup-icons", {"islandAutoHideEnabled": False}, {}),
    ("osd-over-popup-expanded", {"islandAutoHideEnabled": False}, {}),
    ("osd-over-popup-always", {"islandAutoHideEnabled": True}, {}),
    ("osd-over-popup-hidden", {"islandAutoHideEnabled": False}, {}),
    # Dictation shows at once, also over a popup, which comes back after it; a notification during dictation waits.
    ("dictation-over-popup", {"islandAutoHideEnabled": False}, {}),
    ("dictation-arrival", {"islandAutoHideEnabled": False}, {}),
    ("dictation-failed-end", {"islandAutoHideEnabled": False}, {}),
    ("dictation-failed-end-arrival", {"islandAutoHideEnabled": False}, {}),
    ("dictation-result-flash", {"islandAutoHideEnabled": False}, {}),
    ("dictation-critical-slot", {"islandAutoHideEnabled": False}, {}),
    ("dictation-osd", {"islandAutoHideEnabled": False}, {}),
    ("dictation-clock", {"islandAutoHideEnabled": False}, {}),
    ("dictation-hidden", {"islandAutoHideEnabled": False}, {}),
    # A critical notification behind a panel or the battery popup shows as it closes; a normal one does not.
    ("critical-behind-panel", {"islandAutoHideEnabled": False}, {}),
    ("critical-behind-panel-duplicate", {"islandAutoHideEnabled": False}, {}),
    ("critical-behind-panel-switch", {"islandAutoHideEnabled": False}, {}),
    ("critical-behind-panel-closes", {"islandAutoHideEnabled": True}, {}),
    ("critical-behind-panel-cancels", {"islandAutoHideEnabled": False}, {}),
    ("critical-behind-panel-onscreen", {"islandAutoHideEnabled": False}, {}),
    ("critical-behind-panel-osd", {"islandAutoHideEnabled": False}, {}),
    ("critical-behind-panel-dictation", {"islandAutoHideEnabled": False}, {}),
    ("critical-behind-panel-battery", {"islandAutoHideEnabled": False}, {}),
    ("critical-behind-panel-screens", {"islandAutoHideEnabled": False}, {}),
    ("popup-two-islands", {"islandAutoHideEnabled": False}, {}),
    ("popup-app-action", {"islandAutoHideEnabled": False}, {}),
    ("island-made-later", {"islandAutoHideEnabled": False}, {}),
    ("fonts", {"islandAutoHideEnabled": False}, {"FONTCONFIG_FILE": str(EMPTY_FONTS)}),
]


def fixture(root, directory):
    fixture = directory / "fixture"
    shutil.copytree(root / "qml", fixture / "qml")
    for name in ("FakeCoverWatch.qml", "FakeOverlayRemap.qml", "auto_hide_states.js"):
        shutil.copy2(root / "tests" / name, fixture)
    shutil.copy2(root / "tests/auto_hide_states.qml", fixture / "shell.qml")
    island = (root / "DynamicIslandWindow.qml").read_text()
    for old, new in (
        ("    CoverWatch {\n        id: coverWatch\n",
         "    FakeCoverWatch {\n        id: coverWatch\n        container: islandContainer\n"),
        ("    OverlayRemap {\n        id: overlayRemap\n",
         "    FakeOverlayRemap {\n        id: overlayRemap\n"),
        ("readonly property bool autoHidePointerInside: root.pointerOverIsland()",
         "readonly property bool autoHidePointerInside: coverWatch.pointerInside || root.pointerOverIsland()"),
        ("readonly property bool musicPlaying: ",
         "readonly property bool musicPlaying: Quickshell.env(\"MUSIC_PLAYING\") === \"1\" || "),
    ):
        assert island.count(old) == 1, old
        island = island.replace(old, new)
    (fixture / "DynamicIslandWindow.qml").write_text(island)
    return fixture


def main():
    root = Path(__file__).resolve().parents[1]
    build = Path(sys.argv[1]).resolve()
    if not os.environ.get("WAYLAND_DISPLAY"):
        raise SystemExit("This integration test requires a Wayland session.")
    with tempfile.TemporaryDirectory(prefix="flotsam-auto-hide-test-") as work:
        directory = Path(work)
        shell = fixture(root, directory)
        # No service directories: tests must not start desktop daemons.
        bus_config = directory / "bus.conf"
        bus_config.write_text("""<busconfig>
            <type>session</type><listen>unix:tmpdir=/tmp</listen><auth>EXTERNAL</auth>
            <policy context="default">
                <allow send_destination="*"/><allow receive_sender="*"/><allow own="*"/>
            </policy>
        </busconfig>""")
        bus = subprocess.Popen(
            ["dbus-daemon", "--nofork", "--print-address=1", f"--config-file={bus_config}"],
            stdout=subprocess.PIPE, text=True,
        )
        try:
            if not select.select([bus.stdout], [], [], 3)[0]:
                raise RuntimeError("Private D-Bus did not start")
            run_cases(shell, directory, build, bus.stdout.readline().strip())
        finally:
            bus.terminate()
            bus.wait(timeout=3)


def run_cases(shell, directory, build, bus):
    settings = directory / "config" / "flotsam"
    settings.mkdir(parents=True)
    failures = []
    # Optional: the names of the scenarios to run, separated by spaces.
    only = os.environ.get("AUTOHIDE_ONLY", "").split()
    for scenario, config, extra in CASES:
        if only and scenario not in only:
            continue
        (settings / "userconfig.json").write_text(json.dumps({"islandAutoHideDelayMs": 300, **config}))
        env = os.environ.copy()
        env.update(
            AUTOHIDE_CASE=scenario, QT_QPA_PLATFORM="wayland", QML_IMPORT_PATH=str(build),
            XDG_CONFIG_HOME=str(directory / "config"), XDG_CACHE_HOME=str(directory / "cache"),
            XDG_STATE_HOME=str(directory / "state"), QT_QUICK_CONTROLS_STYLE="Basic",
            DBUS_SESSION_BUS_ADDRESS=bus, DBUS_SYSTEM_BUS_ADDRESS=bus, FLOTSAM_WIFI_TEST_ISOLATED="1", **extra,
        )
        result = subprocess.run(
            ["quickshell", "--no-color", "-p", str(shell)], env=env,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=30,
        )
        log = result.stdout
        errors = [line for line in log.splitlines() if any(
            pattern in line for pattern in (" ERROR:", "TypeError:", "ReferenceError:", "AUTOHIDE_TEST_FAIL"))]
        passed = next((line for line in log.splitlines() if "AUTOHIDE_TEST_PASS" in line), None)
        if result.returncode or not passed or errors:
            failures.append(f"--- {scenario}\n" + "\n".join(errors or log.splitlines()[-30:]))
        else:
            print(passed.split("AUTOHIDE_TEST_PASS ")[1])
    if failures:
        raise SystemExit("\n".join(failures))


if __name__ == "__main__":
    main()
