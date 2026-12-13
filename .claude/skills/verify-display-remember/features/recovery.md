# Recover from display and profile changes

The app follows displays and profile files that change behind its back. It keeps the display list current, reports only lasting problems, and never swaps in another profile.

## Sub-features

- `recovery-pending` refreshes again when a change arrives during a refresh.
- `recovery-transient` retries a failed automatic refresh without an alert.
- `recovery-deleted` turns auto-restore off when the selected profile disappears, and selects no other profile.
- `recovery-relaunch` explains at launch that the selected profile is gone.
- `recovery-symlink` lists profiles when their folder is a symlink.

## How to get to it (user POV)

- Reconnect a display, wake the Mac, or switch back to the app.
- Delete, move, or link files in the profile folder.

## Driving it with verify

Preconditions: two connected displays.

```bash
main="Display Remember"
settings="Display Remember Settings"
profiles=$(verify profiles)
gone="The saved layout is no longer available"
for name in Alpha Desk; do
	verify ui fill "Name for the saved layout" "$name"
	verify ui -w "$main" press AXButton "Save Current Layout"
	verify ui wait "Saved “${name}”"
done

before=$(verify reads)
verify fault delay 2
verify ui -w menu press AXMenuItem "Refresh Displays"
sleep 1
verify ui -w menu press AXMenuItem "Refresh Displays"
sleep 6
verify fault none
test "$(($(verify reads) - before))" = 2

verify ui hide
sleep 1
verify fault fail 2
verify ui activate
sleep 5
test -z "$(verify ui tree | grep AXSheet)"
test -z "$(verify ui tree | grep 'Could not complete')"

verify ui -w menu press AXMenuItem "Settings…"
verify ui -w "$settings" choose "Check interval" "2 seconds"
verify ui -w "$main" press AXCheckBox "Restore after reconnect or wake"
verify ui wait "Your saved layout is in place"
mv "$profiles/Desk.json" "$profiles/../Desk.json"
verify ui wait "$gone"
test "$(verify prefs autoRestore)" = 0
verify ui -w "$main" press AXButton "Refresh"
sleep 2
test "$(verify ui value AXPopUpButton "Saved layout")" = "Choose a layout"

mv "$profiles/../Desk.json" "$profiles/Desk.json"
verify ui -w "$main" press AXButton "Refresh"
sleep 2
verify ui -w "$main" choose "Saved layout" "Desk"
sleep 1
test "$(verify prefs selectedProfileName)" = "Desk.json"
mv "$profiles" "$profiles-moved"
ln -s "$profiles-moved" "$profiles"
verify restart
test "$(verify ui value AXPopUpButton "Saved layout")" = "Desk"

rm "$profiles/Desk.json"
verify restart "$gone"
```

## Gotchas

- `verify ui activate` does not always bring the app forward, so the transient check can pass without a refresh. `RefreshTests` covers that case deterministically.
