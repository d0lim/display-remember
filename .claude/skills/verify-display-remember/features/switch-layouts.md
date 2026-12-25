# Switch layouts with the displays

With the option on, auto-restore selects the saved layout that matches the connected displays when the selected one does not.

## Sub-features

- `switch-off-by-default` waits with the selected layout until the user turns the option on.
- `switch-layouts` selects the matching layout and keeps auto-restore on.
- `switch-menu` shows the selected layout in the menu bar menu.

## How to get to it (user POV)

- Save one layout for each combination of displays.
- In Settings, turn on **Restore after reconnect or wake** and **Switch layouts with your displays**.
- Turn a display off or on.

## Driving it with verify

Preconditions: one or more connected displays.

- **Set up.** `Other.json` is a copy of `Desk.json` with one more display, so it stands for a combination that is not connected.
- **Option off.** Auto-restore waits, and `Other` stays selected.
- **Option on.** The selection changes to `Desk`. The displays already match it, so the engine receives no apply command.

```bash
profiles=$(verify profiles)
main="Display Remember"
settings="Display Remember Settings"
verify ui press AXButton "Save Current Layout"
verify ui wait "Saved “Desk”"
python3 -I - "$profiles" <<'PY'
import copy, json, sys
profile = json.load(open(sys.argv[1] + "/Desk.json"))
profile["name"] = "Other"
extra = copy.deepcopy(profile["displays"][0])
extra.update(key="fictional", label="Fictional Display", mirrors=[],
             match={"vendor": 4660, "product": 1001, "serialText": "FICTIONAL-1"})
extra["settings"].update(enabled=True, x=20000, y=0)
profile["displays"].append(extra)
json.dump(profile, open(sys.argv[1] + "/Other.json", "w"))
PY
verify ui -w "$main" press AXButton "Refresh"
sleep 2
verify ui -w "$main" choose "Saved layout" "Other"

verify ui -w menu press AXMenuItem "Settings…"
sleep 1
verify ui -w "$settings" choose "Check interval" "2 seconds"
test "$(verify prefs switchLayouts)" = 0
verify ui -w "$main" press AXCheckBox "Restore after reconnect or wake"
verify ui wait "Auto-restore is waiting. See operation details."
sleep 5
test "$(verify prefs selectedProfileName)" = "Other.json"

verify ui -w "$settings" press AXCheckBox "Switch layouts with your displays"
verify ui -w "$main" wait "Keeps the layout that matches your connected displays"
verify ui wait "Your saved layout is in place"
test "$(verify prefs selectedProfileName)" = "Desk.json"
test "$(verify prefs autoRestore)" = 1
test "$(verify ui value AXPopUpButton "Saved layout")" = "Desk"
verify ui -w menu tree | grep "Layout: Desk"
test "$(verify applied)" = 0
```

## Gotchas

- The simulation cannot unplug a display. `RefreshTests` covers unplugging, reconnecting, and the restore that follows a switch. Check a real unplug on hardware and report it as a manual check.
- The status "Switched to “Desk”" lasts for one interval, so the recipe waits for the status that follows it.
- A pop-up pressed while the Settings window is still opening can lose its menu, so the recipe waits a second first.
