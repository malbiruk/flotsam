<h1 align="center">flotsam</h1>

<p align="center">A dynamic island for Wayland, with a control center, notifications and a music player.</p>

<p align="center">
  <img src="docs/preview/hero.webp" width="100%" alt="The island at the top of the screen with the playing track, sound bars and the clock, above two windows">
</p>

At rest it shows the time, the playing track, unread notifications and a low battery. Panels:

- **Control center**: Wi-Fi, Bluetooth, brightness, sound with a mixer, microphone, tray, screen recorder, power menu
- **Notifications**: flotsam is the notification daemon, with a history and Do Not Disturb
- **Music player**, with synced lyrics on the island if turned on
- **Battery**: time left, health, power modes, charge limit
- **Glance**: CPU, memory, network, storage
- **Clipboard history**, **file shelf**, **calendar** with notes, **timer**, and **weather** if turned on

Small bubbles next to the island show when something uses the camera or the microphone.

| | |
| :---: | :---: |
| <img src="docs/preview/control-center.webp" alt="Control center"> | <img src="docs/preview/calendar.webp" alt="Calendar"><br><img src="docs/preview/timer.webp" alt="Timer"> |
| <img src="docs/preview/player.webp" alt="Music player"><br><img src="docs/preview/notification.webp" alt="Notification"> | <img src="docs/preview/glance.webp" alt="Glance"> |

<img src="docs/preview/file-shelf.webp" width="100%" alt="File shelf with three files">

flotsam is based on [Tide Island](https://github.com/enhaoswen/Tide-island) by [@enhaoswen](https://github.com/enhaoswen) and
[Tide Island Extended](https://github.com/Bimbok/Tide-island-extended) by [@Bimbok](https://github.com/Bimbok). They made the island, its animations and most of
the panels. See [what is different](docs/from-tide-island.md).

## Install

flotsam runs on Wayland compositors with layer-shell and no panel of their own, such as driftwm, Hyprland, niri or Sway. It can't run in GNOME. On KDE, Xfce and other desktops with a panel of their own the service doesn't start, but `flotsam` does. It replaces mako, dunst and swaync.

```bash
git clone https://github.com/malbiruk/flotsam
cd flotsam
./install.sh
```

Run it as a regular user. It asks before it starts and needs the sudo password. It installs the packages it needs, builds flotsam, puts it into `/usr` and starts it as a user
service. At the end it asks whether to remove the packages that were only needed for building. Keep the folder for updates and for removing it. At the first start flotsam
Settings opens.

| Distribution | What to expect |
| --- | --- |
| Arch and derivatives | Quickshell comes from the repositories. |
| Fedora 43 and newer | The installer builds Quickshell 0.3.2 too, and needs 4 to 5 GB of memory. |
| Ubuntu 26.04 and newer, openSUSE Tumbleweed | Like Fedora. |
| Debian 13 | Like Fedora, but Quickshell needs a newer `wayland-protocols` from [backports](https://backports.debian.org/Instructions/). The installer says what to do. |
| Debian 12, Ubuntu 24.04 and what is based on them, such as Linux Mint 22 | Not supported. Their Qt is older than 6.6. |
| Silverblue, Bazzite and other systems with a read-only `/usr` | Not supported. |
| Others | Install Quickshell 0.3 or newer, Qt 6.6 or newer and the [build tools](CONTRIBUTING.md#build-and-test) yourself, then run `./install.sh --skip-deps`. |

Update, in the folder of the clone:

```bash
git pull
./install.sh
```

Remove:

```bash
./install.sh --uninstall
```

[Install](docs/install.md) has the installer's options, what to do if the service doesn't start, and what a removal asks and leaves.

## Quick start

- A left click on the island opens the control center, a right click the glance, a middle click the clipboard history.
- Left click on the track, the bell or the battery opens what belongs to it.
- Drag files onto the island for the file shelf.
- In the control center, click the time for the timer, the date for the calendar and the battery for the battery panel. In the calendar, click a day to write a note.
- In the control center, a sideways two-finger swipe flips to the glance and back.
- `Escape` or a click outside closes a panel. The file shelf stays until `Escape` or a click on its background.

flotsam binds no keys. Bind these in the compositor, for example in Sway with `bindsym $mod+c exec flotsam toggleControlCenter`:

| Command | What it does |
| --- | --- |
| `flotsam toggleControlCenter` | opens and closes the control center |
| `flotsam toggleNotificationCenter` | notifications |
| `flotsam toggleClipboard` | clipboard history |
| `flotsam togglePlayer` | music player |
| `flotsam toggleGlance` | glance |
| `flotsam toggleCalendar`, `toggleWeather`, `toggleFileShelf`, `togglePrivacy`, `togglePowerMenu` | the panel in the name |
| `flotsam showTimer` | opens the timer |
| `flotsam recorder toggle` | starts and stops a recording |
| `flotsam island toggle` | hides and shows the island |

`quickshell ipc -p /usr/share/flotsam show` lists all of them. Those of the target `tide` work without its name, as above.

By default the island slides away while a window covers it, on driftwm. On other compositors it stays visible. The other modes are in the settings.

## Settings

Everything is in flotsam Settings, which opens from the launcher or with `flotsam-settings`. Changes apply at once. It writes `~/.config/flotsam/userconfig.json`, which
can also be edited by hand. Comments in it are lost at the next save.

[Settings](docs/settings.md) has the hiding modes, fonts and size, colors, the caffeine button, the clipboard history, the charge limit and power modes.

## Documentation

- [Install](docs/install.md): the installer's options, if the service doesn't start, what a removal asks and leaves
- [Settings](docs/settings.md): when the island hides, fonts and size, colors, caffeine button, clipboard history, charge limit, power modes
- [Compositors](docs/compositors.md): the protocols it needs, the optional tools, which screen shows a panel
- [Privacy](docs/privacy.md): what goes online, and what is kept on disk
- [Performance](docs/performance.md): memory and CPU next to other shells
- [From Tide Island](docs/from-tide-island.md): moving over, and what is different

## Help and contributing

[Open an issue](https://github.com/malbiruk/flotsam/issues), one topic each, with the distribution, the compositor and the output of `journalctl --user -u flotsam -b`. A larger change starts
with an issue.

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License and thanks

Copyright (C) 2026 enhaoswen, Bimbok, malbiruk and contributors. [GPL-3.0](LICENSE), like both Tide Islands. Bundled with it are Inter and Lora (OFL-1.1), Symbols Nerd Font (MIT, with icon sets under their own licences)
and the lyrics helper, a rewrite of LyricsMPRIS-Rust (MIT). Their texts are in [`licenses/`](licenses/).

Thanks to [@enhaoswen](https://github.com/enhaoswen) for Tide Island, to [@Bimbok](https://github.com/Bimbok) for Tide Island Extended, to
[@gozhuimeng](https://github.com/gozhuimeng) and [@LatifKovani](https://github.com/LatifKovani), whom Tide Island thanks for their work, to everyone else in the git history, and to
[Quickshell](https://quickshell.org), which flotsam runs on.
