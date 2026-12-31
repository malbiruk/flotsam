# Install

The short version is in the [README](../README.md#install).

## Options

`./install.sh --check-deps` shows what is there and what is missing, `--dry-run` what an install would do, `--help` the other options.

## After an update of Qt

On Fedora, Debian, Ubuntu and openSUSE the installer has built Quickshell for the Qt that was there, and it may not start with a newer one. Run `./install.sh` again: it builds Quickshell
again if Qt has changed. Arch updates both together.

## It doesn't start?

See `journalctl --user -u flotsam -b`. The service needs a session that gives `WAYLAND_DISPLAY` to systemd and then starts `graphical-session.target`. In a session that
doesn't, put `flotsam` into the compositor's autostart. Its messages are then not in the journal. Run `flotsam` in a terminal to see them.

## Remove

`--uninstall` asks whether to remove the Quickshell it built and the packages that were only needed for building. It lists the other packages that were installed and leaves them, since other programs
may use them by now. `--uninstall --remove-deps` removes them all, apart from those that something else needs, and prints the command for what came with them.

The settings stay in `~/.config/flotsam`, and the clipboard history in `~/.cache/cliphist` and `~/.cache/flotsam`.
