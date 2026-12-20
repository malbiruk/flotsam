#!/usr/bin/env python3
"""The island shows over a fullscreen window: a hidden surface is mapped again on the overlay layer.

Starts its own headless sway (no session needed), a private D-Bus, a fullscreen foot window and the island under
Quickshell with WAYLAND_DEBUG. A display counts as shown when a grim shot of the top of the screen differs from the
shot without it; a re-map is a get_layer_surface request in Quickshell's wire log. A re-mapped display comes up at
its final width.
Needs sway, swaymsg, grim, foot, wtype, dbus-daemon and quickshell in PATH. Not run by ctest. Run after building:
    python3 tests/island_remap_tests.py build
The environment reaches Quickshell, e.g. QT_WAYLAND_FORCE_NONBLOCKING_SWAP_SUPPORT=0 for QtWayland's blocking
swap. Logs are kept in build/island-remap-logs.
"""

import json
import operator
import os
from pathlib import Path
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time

TOOLS = ("sway", "swaymsg", "grim", "foot", "wtype", "dbus-daemon", "quickshell")
REGION = (360, 0, 1200, 420)  # x, y, width, height: the top middle of the 1920x1080 output
APP_ID = "island-remap-fullscreen"
# The fullscreen foot window alone in REGION.
BACKGROUND = bytes.fromhex("e0e0e0") * (REGION[2] * REGION[3])
# The IPC call, and how long after it the display is checked: until about 300 ms before it ends.
DISPLAYS = {
    "volume": (("volume",), 0.95),  # the island's 1250 ms transient
    "notification": (("notify", "3000"), 2.7),
    "control center": (("controlCenter",), 1.2),  # open until asked again
}
SESSION_VARIABLES = ("WAYLAND_DISPLAY", "WAYLAND_SOCKET", "DISPLAY", "SWAYSOCK", "I3SOCK", "NIRI_SOCKET",
                     "HYPRLAND_INSTANCE_SIGNATURE")
# Binding loops anywhere, and script errors in flotsam's own QML, which Quickshell names @path.
QML_ERROR = re.compile(r"Binding loop detected|@\S+\.qml\[[^\]]*\]: (TypeError|ReferenceError)")


def shown(shot, reference):
    """Whether some pixel of the shot differs from the reference by more than 40 in a channel."""
    if shot == reference:
        return False
    row = REGION[2] * 3
    for start in range(0, len(shot), row):
        a, b = shot[start:start + row], reference[start:start + row]
        if a != b and max(map(abs, map(operator.sub, a, b))) > 40:
            return True
    return False


def difference_rows(shot, reference):
    """For each row of the shot that differs from the reference: each pixel's largest channel difference."""
    row = REGION[2] * 3
    rows = []
    for start in range(0, len(shot), row):
        a, b = shot[start:start + row], reference[start:start + row]
        if a != b:
            rows.append([max(abs(a[i] - b[i]), abs(a[i + 1] - b[i + 1]), abs(a[i + 2] - b[i + 2]))
                         for i in range(0, row, 3)])
    return rows


def capsule(rows):
    """The capsule's body difference (the most common difference over 20) and its width: the widest span of pixels
    that differ by at least half of that, so content lighter than the body inside it does not count."""
    counts = [0] * 256
    for differences in rows:
        for difference in differences:
            counts[difference] += 1
    body = max(range(21, 256), key=counts.__getitem__)
    width = 0
    for differences in rows:
        inside = [x for x, difference in enumerate(differences) if difference >= body / 2]
        if inside:
            width = max(width, inside[-1] - inside[0] + 1)
    return body, width


def keyboard_hold(log):
    """A problem with the keyboard of the first surface made in log, or None: interactivity 0 from
    get_layer_surface until the surface's first buffer is committed, on demand (2) after."""
    lines = log.splitlines()
    for index, line in enumerate(lines):
        made = re.search(r"get_layer_surface\(new id (zwlr_layer_surface_v1#\d+), (wl_surface#\d+)", line)
        if made:
            break
    else:
        return "no new surface for the keyboard check"
    layer, surface = made.groups()
    after = lines[index + 1:]
    buffer = next((i for i, line in enumerate(after) if f"{surface}.attach(wl_buffer" in line), None)
    commit = next((i for i, line in enumerate(after)
                   if buffer is not None and i > buffer and f"{surface}.commit()" in line), None)
    if commit is None:
        return "the new surface committed no buffer"
    values = [(i, re.search(r"set_keyboard_interactivity\((\d)\)", line)[1]) for i, line in enumerate(after)
              if f"{layer}.set_keyboard_interactivity(" in line]
    # None sent before the first buffer: the protocol's default, 0.
    early = [value for i, value in values if i < commit] or ["0"]
    late = [value for i, value in values if i > commit]
    if set(early) != {"0"}:
        return f"keyboard interactivity before the first buffer: {early}, expected 0"
    if "2" not in late:
        return f"keyboard interactivity after the first buffer: {late}, expected 2"
    return None


def clear_of_minute(seconds):
    """Waits until the minute will not change in the next `seconds`: a still island draws its clock then."""
    left = 60 - time.time() % 60
    if left < seconds:
        time.sleep(left + 0.5)


def end(process, timeout):
    """Terminates process, and kills it if it still runs after `timeout` s."""
    if process.poll() is not None:
        return
    process.terminate()
    try:
        process.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()


def fixture(root, directory):
    shell = directory / "shell"
    shutil.copytree(root / "qml", shell / "qml")
    shutil.copy2(root / "tests/island_remap.qml", shell / "shell.qml")
    island = (root / "DynamicIslandWindow.qml").read_text()
    old = "readonly property bool musicPlaying: "
    assert island.count(old) == 1, old
    island = island.replace(old, old + "Quickshell.env(\"MUSIC_PLAYING\") === \"1\" || ")
    (shell / "DynamicIslandWindow.qml").write_text(island)
    return shell


class Session:
    """One sway with a foot window, and Quickshell, started again when its config changes."""

    def __init__(self, root, build, directory, logs):
        self.build, self.directory, self.logs = build, directory, logs
        self.shell = fixture(root, directory)
        self.settings = directory / "config" / "flotsam"
        self.settings.mkdir(parents=True)
        runtime = directory / "runtime"
        runtime.mkdir(mode=0o700)
        self.env = {key: value for key, value in os.environ.items() if key not in SESSION_VARIABLES}
        self.env.update(
            XDG_RUNTIME_DIR=str(runtime), XDG_CONFIG_HOME=str(directory / "config"),
            XDG_CACHE_HOME=str(directory / "cache"), XDG_STATE_HOME=str(directory / "state"),
            # Not the session's own driftwm, which the island asks about windows.
            DRIFTWM_SOCKET=str(runtime / "no-driftwm.sock"),
        )
        self.processes = []
        self.quickshell = None
        self.config = None
        self.runs = 0
        self.fullscreen_on = False
        self.animating = False
        self.problems, self.notes = [], []
        self.read_to = {}  # how far check_qml_log read each Quickshell log

    def spawn(self, command, log, **env):
        with open(self.logs / log, "wb") as out:
            process = subprocess.Popen(command, env=dict(self.env, **env), stdout=out, stderr=subprocess.STDOUT)
        self.processes.append(process)
        return process

    def start(self):
        bus_config = self.directory / "bus.conf"
        # No service directories: tests must not start desktop daemons.
        bus_config.write_text("""<busconfig>
            <type>session</type><listen>unix:tmpdir=/tmp</listen><auth>EXTERNAL</auth>
            <policy context="default">
                <allow send_destination="*"/><allow receive_sender="*"/><allow own="*"/>
            </policy>
        </busconfig>""")
        with open(self.logs / "dbus.log", "wb") as out:
            bus = subprocess.Popen(["dbus-daemon", "--nofork", "--print-address=1", f"--config-file={bus_config}"],
                                   stdout=subprocess.PIPE, stderr=out, text=True)
        self.processes.append(bus)
        if not select.select([bus.stdout], [], [], 3)[0]:
            raise RuntimeError("Private D-Bus did not start")
        address = bus.stdout.readline().strip()
        self.env.update(DBUS_SESSION_BUS_ADDRESS=address, DBUS_SYSTEM_BUS_ADDRESS=address)

        sway_config = self.directory / "sway.conf"
        sway_config.write_text("output * resolution 1920x1080\ndefault_border none\nxwayland disable\n")
        self.spawn(["sway", "-c", str(sway_config)], "sway.log", WLR_BACKENDS="headless", WLR_RENDERER="pixman",
                   WLR_LIBINPUT_NO_DEVICES="1", WLR_HEADLESS_OUTPUTS="1")
        runtime = Path(self.env["XDG_RUNTIME_DIR"])
        for _ in range(100):
            sockets = [path for path in runtime.glob("wayland-*") if not path.name.endswith(".lock")]
            ipc = list(runtime.glob("sway-ipc.*.sock"))
            if sockets and ipc:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError(f"sway did not start, see {self.logs / 'sway.log'}")
        self.env.update(WAYLAND_DISPLAY=sockets[0].name, SWAYSOCK=str(ipc[0]))

        # A keyboard on the seat, so that focus moves on the wire. It stays for an hour.
        self.spawn(["wtype", "-s", "3600000", "-k", "Shift_L"], "wtype.log")
        time.sleep(0.3)
        self.foot_log = self.logs / "foot.log"
        self.spawn(["foot", "--config=/dev/null", f"--app-id={APP_ID}", "-o", "colors.background=e0e0e0",
                    "-o", "colors.foreground=e0e0e0", "sleep", "100000"], self.foot_log.name, WAYLAND_DEBUG="1")
        for _ in range(50):
            if APP_ID in self.swaymsg("-t", "get_tree"):
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("The foot window did not appear")

    def stop(self):
        for process in reversed(self.processes):
            end(process, 5)

    def swaymsg(self, *args):
        return subprocess.run(["swaymsg", *args], env=self.env, capture_output=True, text=True, timeout=10,
                              check=True).stdout

    def start_quickshell(self, config):
        if self.quickshell and self.quickshell.poll() is None and config == self.config:
            return
        if self.quickshell:
            end(self.quickshell, 10)
        (self.settings / "userconfig.json").write_text(json.dumps({"islandBatteryMode": "never", **config}))
        self.runs += 1
        self.log = self.logs / f"quickshell-{self.runs}.log"
        self.quickshell = self.spawn(
            ["quickshell", "--no-color", "-p", str(self.shell)], self.log.name, WAYLAND_DEBUG="1",
            QT_QPA_PLATFORM="wayland", QML_IMPORT_PATH=str(self.build), QT_QUICK_CONTROLS_STYLE="Basic",
            FLOTSAM_WIFI_TEST_ISOLATED="1", MUSIC_PLAYING="1")
        self.config = config
        self.animating = False
        for _ in range(100):
            if self.quickshell.poll() is not None:
                raise RuntimeError(f"Quickshell exited, see {self.log}")
            try:
                self.state()
                break
            except (RuntimeError, ValueError):
                time.sleep(0.2)
        else:
            raise RuntimeError(f"The island did not come up, see {self.log}")
        time.sleep(1.5)
        self.rest = self.state()

    def ipc(self, *args):
        try:
            result = subprocess.run(["quickshell", "ipc", "-p", str(self.shell), "call", "remap", *args],
                                    env=self.env, capture_output=True, text=True, timeout=10)
        except subprocess.TimeoutExpired:
            raise RuntimeError(f"Quickshell did not answer ipc {' '.join(args)} in 10 s")
        if result.returncode:
            raise RuntimeError(f"ipc {' '.join(args)}: {result.stderr.strip()}")
        return result.stdout.strip()

    def state(self):
        return json.loads(self.ipc("state"))

    def log_size(self, log=None):
        return (log or self.log).stat().st_size

    def log_since(self, mark, log=None):
        with open(log or self.log, "rb") as file:
            file.seek(mark)
            return file.read().decode(errors="replace")

    def shot(self):
        x, y, width, height = REGION
        ppm = subprocess.run(["grim", "-t", "ppm", "-g", f"{x},{y} {width}x{height}", "-"], env=self.env,
                             capture_output=True, timeout=10, check=True).stdout
        return ppm.split(b"\n", 3)[3]

    def fullscreen(self, on, settle=True):
        if on == self.fullscreen_on:
            return
        self.swaymsg(f'[app_id="{APP_ID}"] fullscreen {"enable" if on else "disable"}')
        self.fullscreen_on = on
        if settle:
            time.sleep(1.5)

    def animate(self, on):
        if on == self.animating:
            return
        self.ipc("setAnimate", "true" if on else "false")
        self.animating = on
        time.sleep(1.0)

    def check(self, ok, problem):
        if not ok:
            self.problems.append(problem)

    def check_animating(self):
        """The island draws all the time: the visualizer shows and the surface commits (on the desktop)."""
        mark = self.log_size()
        time.sleep(0.5)
        commits = self.log_since(mark).count(".commit()")
        visualizer = self.state()["cava"]
        self.check(visualizer and commits >= 5,
                   f"the island does not animate: visualizer {visualizer}, {commits} commits in 0.5 s")

    def wait_still(self, quiet=1.0, timeout=10):
        """Until Quickshell has committed nothing for `quiet` s: the clock's QML Timer can fire well after the minute."""
        end_at = time.time() + timeout
        while time.time() < end_at:
            mark = self.log_size()
            time.sleep(quiet)
            if ".commit()" not in self.log_since(mark):
                return
        self.problems.append(f"the island did not stop drawing in {timeout} s")

    def check_hidden(self):
        self.check(self.shot() == BACKGROUND, "something is drawn over the fullscreen window at rest")

    def wait_rest(self):
        """Until the island's state, layer and auto-hide are as at rest, then a little longer."""
        for _ in range(40):
            state = self.state()
            if all(state[key] == self.rest[key] for key in ("state", "layer", "autoHide")):
                time.sleep(0.5)
                return
            time.sleep(0.2)
        self.problems.append(f"the island did not come back to rest: {state}")

    def asked_at(self, mark):
        """The wall-clock time of the request the test shell logged after `mark`."""
        for _ in range(40):
            logged = re.search(r"REMAP_TEST (\d+) ", self.log_since(mark))
            if logged:
                return int(logged[1]) / 1000
            time.sleep(0.05)
        raise RuntimeError("the request is not in Quickshell's log")

    def check_qml_log(self):
        """A problem for each line of the Quickshell logs, not read before, that matches QML_ERROR."""
        for log in sorted(self.logs.glob("quickshell-*.log")):
            start = self.read_to.get(log, 0)
            with open(log, "rb") as file:
                file.seek(start)
                text = file.read()
            text = text[:text.rfind(b"\n") + 1]  # whole lines only
            self.read_to[log] = start + len(text)
            for line in text.decode(errors="replace").splitlines():
                self.check(not QML_ERROR.search(line), f"{log.name}: {line.strip()}")

    def display(self, what, reference, remaps):
        """Asks for a display: it shows within 1 s of the request, stays once shown, takes `remaps` re-maps
        (a number, or a set of the numbers allowed), and, re-mapped, comes up at its final width. Returns the log
        position before the request."""
        request, check_for = DISPLAYS[what]
        mark = self.log_size()
        self.ipc(*request)
        asked = self.asked_at(mark)
        seen, gaps, shots = None, 0, []
        while (at := time.time() - asked) < check_for:
            shot = self.shot()
            if shown(shot, reference):
                seen = at if seen is None else seen
                if at <= seen + 0.6:
                    shots.append((at, shot))
            elif seen is not None:
                gaps += 1
        if seen is None:
            self.problems.append(f"{what} not shown in {check_for} s")
        else:
            self.check(seen <= 1.0, f"{what} shown only at +{seen * 1000:.0f} ms")
        self.check(not gaps, f"{what} gone again in {gaps} shots after it showed")
        self.notes.append(f"{what} " + ("never" if seen is None else f"+{seen * 1000:.0f} ms"))
        if what == "control center":
            self.ipc(*request)  # closes it
        self.wait_rest()
        if reference == BACKGROUND:
            self.check(self.shot() == BACKGROUND, f"something is drawn over the fullscreen window after {what}")
        count = self.log_since(mark).count("get_layer_surface(")
        allowed = {remaps} if isinstance(remaps, int) else remaps
        self.check(count in allowed, f"{what} took {count} re-maps, expected {remaps}")
        self.notes[-1] += f" {count} re-map"
        if count and shots:
            self.check_final_width(what, shots, reference, min(seen + 0.5, check_for))
        elif count:
            self.problems.append(f"{what} re-mapped, but no shot of it for the width check")
        elif allowed != {0}:
            self.notes[-1] += ", width not checked"
        return mark

    def check_final_width(self, what, shots, reference, final_at):
        """A re-mapped display comes up at its final width: in the first shot where it is at least half opaque, its
        width is within 4 % of its width at `final_at` (0.5 s after it showed, when its reveal is over, or the end of
        its check window if that comes first: the volume display leaves at 1.25 s)."""
        final_at, final = min(shots, key=lambda taken: abs(taken[0] - final_at))
        full, final_width = capsule(difference_rows(final, reference))
        for at, shot in shots:
            body, width = capsule(difference_rows(shot, reference))
            if body >= full / 2:
                break
        else:
            self.problems.append(f"{what} never at least half opaque")
            return
        self.check(abs(width - final_width) <= 0.04 * final_width,
                   f"{what} first at least half opaque at +{at * 1000:.0f} ms {width} px wide, "
                   f"{final_width} px at +{final_at * 1000:.0f} ms")
        self.notes[-1] += f", {width} of {final_width} px wide at +{at * 1000:.0f} ms"


def case_desktop(s):
    """No fullscreen window: the island moves to the overlay layer in place."""
    s.start_quickshell({})
    s.fullscreen(False)
    s.animate(False)
    clear_of_minute(10)
    s.wait_still()
    reference = s.shot()  # the resting island
    s.display("volume", reference, remaps=0)
    s.display("notification", reference, remaps=0)


def case_still(s):
    """A still island: the first display after the fullscreen window came finds the window drawn (no re-map);
    one after it ended finds it hidden, as the island drew on the top layer."""
    s.start_quickshell({})
    s.animate(False)
    s.fullscreen(False)
    clear_of_minute(8)
    s.wait_still()
    s.fullscreen(True)
    s.check_hidden()
    s.display("volume", BACKGROUND, remaps=0)
    s.display("notification", BACKGROUND, remaps=1)


def case_animating(s):
    """The visualizer draws all the time, so the hidden window is never drawn: each display re-maps."""
    s.start_quickshell({})
    s.fullscreen(False)
    s.animate(True)
    s.check_animating()
    s.fullscreen(True)
    s.check_hidden()
    s.display("volume", BACKGROUND, remaps=1)
    s.display("notification", BACKGROUND, remaps=1)


def case_popup_time(s):
    """With the island animating on the desktop, a popup lasts its timeout on the wall clock."""
    s.start_quickshell({})
    s.fullscreen(False)
    s.animate(True)
    s.check_animating()
    for number in (1, 2, 3):
        mark = s.log_size()
        s.ipc("notify", "2000")
        s.asked_at(mark)
        for _ in range(50):
            text = s.log_since(mark)
            if re.search(r"REMAP_TEST \d+ open normal", text):
                break
            time.sleep(0.1)
        armed = re.search(r"REMAP_TEST \d+ armed (\d+)", text)
        ended = re.search(r"REMAP_TEST (\d+) open normal", text)
        if not (armed and ended):
            s.problems.append(f"popup {number} did not end in 5 s")
            break
        lasted = int(ended[1]) - int(armed[1])
        commits = text[:ended.start()].count(".commit()")
        s.check(lasted >= 1980, f"popup {number} of 2000 ms ended after {lasted} ms")
        s.check(commits >= 15, f"the island drew only {commits} frames during popup {number}")
        s.notes.append(f"popup {number}: {lasted} ms, {commits} commits")
        s.wait_rest()


def case_five_in_a_row(s):
    """Each display after the one before ended."""
    s.start_quickshell({})
    s.animate(True)
    s.fullscreen(True)
    for what in ("volume", "volume", "notification", "volume", "volume"):
        s.display(what, BACKGROUND, remaps=1)


def case_race(s):
    """The display asked for as the fullscreen window comes, while a frame callback is still outstanding.
    Without a delay the request can come before sway applies the fullscreen, and the plain switch draws it."""
    s.start_quickshell({})
    s.animate(True)
    for delay in (0, 0.03, 0.06):
        s.fullscreen(False)
        s.fullscreen(True, settle=False)
        time.sleep(delay)
        s.display("volume", BACKGROUND, remaps={0, 1} if delay == 0 else 1)


def case_keyboard(s):
    """A re-mapped notification takes no keyboard from the fullscreen window; a re-mapped control center gets it."""
    s.start_quickshell({})
    s.animate(True)
    s.fullscreen(True)
    focus = re.findall(r"wl_keyboard#\d+\.(enter|leave)\(", s.log_since(0, s.foot_log))
    s.check(focus and focus[-1] == "enter", "the fullscreen window does not have the keyboard")
    foot_mark = s.log_size(s.foot_log)
    mark = s.display("notification", BACKGROUND, remaps=1)
    s.check(not re.search(r"wl_keyboard#\d+\.leave\(", s.log_since(foot_mark, s.foot_log)),
            "the fullscreen window lost the keyboard to the notification")
    problem = keyboard_hold(s.log_since(mark))
    s.check(problem is None, f"notification: {problem}")
    mark = s.display("control center", BACKGROUND, remaps=1)
    s.check(re.search(r"wl_keyboard#\d+\.enter\(", s.log_since(mark)), "the control center did not get the keyboard")


def case_osd_over_popup(s):
    """A popup re-mapped over the fullscreen window, a volume key over it, then the same popup again: each shows and
    stays shown for 1 s, 520, 248 and 520 px wide, and only the popup re-maps."""
    s.start_quickshell({})
    s.animate(True)
    s.fullscreen(True)
    s.check_hidden()
    mark = s.log_size()
    for what, request, width in (("popup", ("notify", "6000"), 520), ("volume display", ("volume",), 248),
                                 ("popup again", None, 520)):
        if request:
            asked_mark = s.log_size()
            s.ipc(*request)
            start = s.asked_at(asked_mark)
        else:
            for _ in range(40):
                back = re.search(r"REMAP_TEST (\d+) open split.*REMAP_TEST (\d+) open notification",
                                 s.log_since(asked_mark), re.S)
                if back:
                    break
                time.sleep(0.05)
            else:
                s.problems.append("the popup did not come back after the volume display")
                return
            start = int(back[2]) / 1000
        seen, gaps, shot = None, 0, None
        while (at := time.time() - start) < 1.0:
            shot = s.shot()
            if shown(shot, BACKGROUND):
                seen = at if seen is None else seen
            elif seen is not None:
                gaps += 1
        if seen is None:
            s.problems.append(f"{what} not shown in 1 s")
            return
        s.check(not gaps, f"{what} gone again in {gaps} shots after it showed")
        drawn = capsule(difference_rows(shot, BACKGROUND))[1]
        s.check(abs(drawn - width) <= 0.04 * width, f"{what} {drawn} px wide, expected {width}")
        s.notes.append(f"{what} +{seen * 1000:.0f} ms, {drawn} px wide")
        if what == "popup":
            s.check(s.log_since(mark).count("get_layer_surface(") == 1, "the popup was not re-mapped once")
    s.check(s.log_since(mark).count("get_layer_surface(") == 1, "the volume display or the popup again re-mapped")
    s.wait_rest()
    s.check(s.shot() == BACKGROUND, "something is drawn over the fullscreen window after the popup")


def case_always(s):
    """Always, the island made under the fullscreen window and hidden: each display re-maps."""
    s.fullscreen(True)
    s.start_quickshell({"islandAutoHideEnabled": True})
    s.check(s.rest["autoHide"] == 0, f"the island is not hidden: {s.rest}")
    s.check_hidden()
    s.display("volume", BACKGROUND, remaps=1)
    s.display("notification", BACKGROUND, remaps=1)


def case_above_fullscreen(s):
    """Show over Fullscreen: the resting island is on the overlay layer already, no re-map."""
    s.fullscreen(True)
    s.start_quickshell({"islandAboveFullscreen": True})
    clear_of_minute(10)
    reference = s.shot()  # the resting island over the fullscreen window
    s.check(reference != BACKGROUND, "the resting island is not over the fullscreen window")
    s.display("volume", reference, remaps=0)
    s.display("notification", reference, remaps=0)


# Run in this order: Quickshell starts again only when the config changes.
CASES = [
    ("desktop", case_desktop),
    ("still", case_still),
    ("animating", case_animating),
    ("popup-time", case_popup_time),
    ("five-in-a-row", case_five_in_a_row),
    ("race", case_race),
    ("keyboard", case_keyboard),
    ("osd-over-popup", case_osd_over_popup),
    ("always", case_always),
    ("above-fullscreen", case_above_fullscreen),
]


def main():
    root = Path(__file__).resolve().parents[1]
    build = Path(sys.argv[1]).resolve()
    missing = [tool for tool in TOOLS if not shutil.which(tool)]
    if missing:
        raise SystemExit(f"Not in PATH: {', '.join(missing)} (this test needs {', '.join(TOOLS)}).")
    logs = build / "island-remap-logs"
    shutil.rmtree(logs, ignore_errors=True)
    logs.mkdir()
    started = time.monotonic()
    failed = []
    with tempfile.TemporaryDirectory(prefix="flotsam-island-remap-") as work:
        session = Session(root, build, Path(work), logs)
        try:
            try:
                session.start()
            except RuntimeError as error:
                raise SystemExit(f"Setup failed: {error}")
            for name, case in CASES:
                session.problems, session.notes = [], []
                try:
                    case(session)
                except (RuntimeError, ValueError, subprocess.SubprocessError, OSError) as error:
                    session.problems.append(f"{type(error).__name__}: {error}")
                session.check_qml_log()
                if session.problems:
                    failed.append(name)
                    print(f"FAIL {name}: {'; '.join(session.problems)} ({', '.join(session.notes)})", flush=True)
                else:
                    print(f"PASS {name}: {', '.join(session.notes)}", flush=True)
        finally:
            session.stop()
    print(f"{len(CASES) - len(failed)} of {len(CASES)} cases passed in {time.monotonic() - started:.0f} s, "
          f"logs in {logs}")
    if failed:
        raise SystemExit("FAILED: " + ", ".join(failed))


if __name__ == "__main__":
    main()
