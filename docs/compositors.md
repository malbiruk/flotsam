# Compositors

| Protocol | Needed for |
| --- | --- |
| `wlr-layer-shell` | everything |
| `ext-background-effect-v1` | blur behind the island |
| `wlr-screencopy` | screen recorder |
| `ext-data-control-v1` or `wlr-data-control` | clipboard history |
| `xdg-activation-v1` | a notification can raise its window |

The installer adds `cliphist`, `wl-clipboard` and `cava` (the bars next to the track) where the distribution has them. Install `wf-recorder` for the screen recorder, and
`gtklock`, `swaylock` or `hyprlock` for [Lock](#lock) in the power menu. Dictation with `voxtype` shows on the island
when voxtype writes its state file, which it does by default. The waveform also needs `voxtype-audio-bridge` on your `PATH`: `voxtype setup quickshell` links it there.

A panel opened by a command shows on the first screen that has an island, because Wayland doesn't say which screen has the focus.

To get "When covered" on another compositor, see [CONTRIBUTING.md](../CONTRIBUTING.md#another-compositor).

## Lock

Lock in the power menu starts `gtklock`, `swaylock` or `hyprlock`, the first one that is installed. For another locker, set its command in the settings app under System.

With none of them it runs `loginctl lock-session`, which asks whatever locks the session. If the session isn't marked as locked after three seconds, a notice says that the screen may not be
locked. `swayidle` starts a locker then but doesn't mark the session, so the notice shows although the screen is locked. Setting the locker's command in flotsam ends that: for
`swayidle lock 'waylock -fork-on-lock'` it is `waylock -fork-on-lock`.
