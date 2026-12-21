# Compositors

| Protocol | Needed for |
| --- | --- |
| `wlr-layer-shell` | everything |
| `ext-background-effect-v1` | blur behind the island |
| `wlr-screencopy` | screen recorder |
| `ext-data-control-v1` or `wlr-data-control` | clipboard history |
| `xdg-activation-v1` | a notification can raise its window |

The installer adds `cliphist`, `wl-clipboard` and `cava` (the bars next to the track) where the distribution has them. Install `wf-recorder` for the screen recorder, and
`gtklock` or `swaylock` for Lock in the power menu. For another locker, set its command in the settings. Dictation with `voxtype` shows on the island
when voxtype writes its state file, which it does by default. The waveform also needs `voxtype-audio-bridge` on your `PATH`: `voxtype setup quickshell` links it there.

A panel opened by a command shows on the first screen that has an island, because Wayland doesn't say which screen has the focus.

To get "When covered" on another compositor, see [CONTRIBUTING.md](../CONTRIBUTING.md#another-compositor).
