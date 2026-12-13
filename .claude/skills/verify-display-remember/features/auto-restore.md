# Restore automatically

With auto-restore on, the app checks the displays on an interval and puts them back when they drift from the selected layout.

## Sub-features

- `auto-off-by-default` stays off until the user turns it on.
- `auto-restore` restores a drifted layout after two matching checks.
- `auto-disabled` ignores a drift while it is off.

## How to get to it (user POV)

- In the main window or in Settings, turn on **Restore after reconnect or wake**.
- In the menu bar menu, choose **Auto-restore**.

## Driving it with verify

Preconditions: two connected displays.

- **Turn on.** The footer and the saved preference both change.
- **Drift.** The app restores without another press, and the engine receives one apply command.
- **Turn off.** A new drift stays in place for longer than one full restore cycle.

```bash
profile="$(verify profiles)/Desk.json"
main="Display Remember"
settings="Display Remember Settings"
test "$(verify prefs autoRestore)" = 0
verify ui press AXButton "Save Current Layout"
verify ui wait "Saved “Desk”"

verify ui -w menu press AXMenuItem "Settings…"
verify ui -w "$settings" choose "Check interval" "2 seconds"
verify ui -w "$main" press AXCheckBox "Restore after reconnect or wake"
verify ui wait "Auto-restore on"
test "$(verify prefs autoRestore)" = 1
verify ui wait "Your saved layout is in place"

verify drift
verify ui wait "Saved layout restored automatically" 20
test "$(verify applied)" = 1
verify cli watch "$profile" --once | grep "Layout matches saved profile"

verify ui -w menu press AXMenuItem "Auto-restore"
verify ui wait "Auto-restore off"
test "$(verify prefs autoRestore)" = 0
verify drift
sleep 35
test "$(verify applied)" = 1
```

## Gotchas

- Restores are at least 30 seconds apart. A second drift inside that window is not a failure.
- The success status lasts until the next check, which replaces it after one interval.
- The fake engine cannot stand in for unplugging a display or waking the Mac. Check those on real hardware and report them as manual checks.
