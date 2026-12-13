# Save a layout

Saving records the current arrangement of every connected display under a name, so the user can restore it later.

## Sub-features

- `save-new` writes a profile and selects it.
- `save-duplicate` refuses to overwrite an existing profile.
- `save-empty` disables the save button while the name is blank.

## How to get to it (user POV)

- In the main window, type a name and choose **Save Current Layout**.
- Run `display-remember save FILE --name NAME`. [cli.md](cli.md) covers this path.

## Driving it with verify

Preconditions: a fresh `verify launch`, so no profile exists.

- **Blank name.** The button is disabled, so there is nothing to press.
- **Save.** The status names the layout, the file appears, and the picker selects it.
- **Save again.** An alert appears and the file keeps its contents.

```bash
profile="$(verify profiles)/Verify desk.json"
verify ui fill "Name for the saved layout" " "
verify ui tree | grep 'AXButton "Save Current Layout" disabled'
verify ui fill "Name for the saved layout" "Verify desk"
verify ui press AXButton "Save Current Layout"
verify ui wait "Saved “Verify desk”"
test "$(verify ui value AXPopUpButton "Saved layout")" = "Verify desk"
test "$(verify prefs selectedProfileName)" = "Verify desk.json"
before=$(shasum "$profile")
verify ui press AXButton "Save Current Layout"
verify ui wait "Could not complete the operation. See operation details."
verify ui press AXButton "OK"
test "$(shasum "$profile")" = "$before"
test "$(verify applied)" = 0
```

## Gotchas

- The success status uses curly quotes.
- Import opens a system file panel. This map does not cover it yet.
