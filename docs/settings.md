# Settings

## When the island hides

- **When covered** (default): it slides away while a window lies over the spot where it sits, and comes back when the spot is free. Only driftwm tells flotsam where its windows are.
  On other compositors the island stays visible and keeps its space free.
- **Always**: it hides until the pointer moves to the screen edge where it sits.
- **Never**: it stays visible and keeps its space free.

A hidden island comes out when the pointer moves to the screen edge where it sits, for notifications, for volume and brightness, and when a panel opens.

With Stay for Music and Battery on, the island stays while it shows music or the battery, also when a window covers it. On driftwm it still hides over a fullscreen window. It is off by default.

Notifications, volume and brightness, and open panels show above fullscreen windows. With Show over Fullscreen on, the resting island does too.

## Clock

Format sets 12 or 24 hours. With Seconds on, the island shows seconds too, and the screen is redrawn every second while the island is in view. Seconds is off by default. The control center always shows hours and minutes.

## Fonts and size

flotsam ships Inter and the Nerd Fonts symbols font and uses them by default, whatever fonts the machine has. Text, Headings and Clock can be any installed
font, or the system font, `Sans Serif`: fontconfig's default sans-serif font (Noto Sans on Fedora), not the desktop's interface font.

Text Size sets the clock and song title on the island, the volume, brightness and other displays that pop up on it, dictation, the player and timer, and the
tray menu. The icons of those displays and of dictation grow with it, and so does the width of a collapsed notification popup. Everything else has a fixed size.

The island's height includes its 2 px border.

## Colors

flotsam reads `~/.config/flotsam/colors.json` and follows changes to it. Matugen, pywal and similar tools can write it from a template: plain JSON with Material
names such as `surface`, `on_surface` and `primary`.

## Caffeine button

It keeps the screen awake, and shows in the control center once a command is set for it. flotsam runs the command with `toggle`, and with `status`, where it has
to print `on` or `off`.

## Clipboard history

It is on by default. When it is off, nothing new is recorded. What is there stays, and the clipboard panel can still copy and clear it. When it is turned on again, what is in the clipboard at that moment is recorded too. [Privacy](privacy.md) says what is kept and where.

## Charge limit

If the laptop's kernel driver has one (`charge_control_end_threshold`, or Lenovo's conservation mode), the battery panel can set it. A small root helper writes
it through polkit. The person logged in at the machine needs no password for that.

## Power modes

They come from power-profiles-daemon or tuned-ppd. With TLP instead, switching asks for the password, and it is off until turned on.
