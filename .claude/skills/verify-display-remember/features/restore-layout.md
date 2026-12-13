# Preview and restore a layout

Preview shows the command that a restore would run. Restore runs it and confirms that the displays took the saved arrangement.

## Sub-features

- `restore-preview` shows the plan and changes nothing.
- `restore-button` restores from the main window.
- `restore-menu` restores from the menu bar.
- `restore-noop` sends no command when the layout already matches.

## How to get to it (user POV)

- In the main window, pick a saved layout and choose **Preview** or **Restore Layout**.
- In the menu bar menu, choose **Restore Saved Layout**.
- Run `display-remember apply FILE [--execute]`. [cli.md](cli.md) covers this path.

## Driving it with verify

Preconditions: two connected displays, because `verify drift` moves a secondary display.

- **No-op.** Restoring a layout that already matches sends no apply command.
- **Preview.** After a drift, the preview status appears and the engine receives no apply command.
- **Restore.** One apply command goes out, and the CLI confirms that the simulated displays match.

```bash
profile="$(verify profiles)/Desk.json"
verify ui press AXButton "Save Current Layout"
verify ui wait "Saved “Desk”"
verify ui press AXButton "Restore Layout"
verify ui wait "Layout restored and verified"
test "$(verify applied)" = 0

verify drift
verify ui press AXButton "Preview"
verify ui wait "Preview only"
test "$(verify applied)" = 0
verify cli watch "$profile" --once | grep "Would apply"

verify ui press AXButton "Restore Layout"
verify ui wait "Layout restored and verified"
test "$(verify applied)" = 1
verify cli watch "$profile" --once | grep "Layout matches saved profile"

verify drift
verify ui -w menu press AXMenuItem "Refresh Displays"
verify ui wait "displays connected"
verify ui -w menu press AXMenuItem "Restore Saved Layout"
verify ui wait "Layout restored and verified"
test "$(verify applied)" = 2
verify cli watch "$profile" --once | grep "Layout matches saved profile"
```

## Gotchas

- A status can survive from an earlier step. Change it with a refresh or a preview before you wait for the same text again.
- The fake engine only moves displays. Resolution, rotation, and mirroring changes exit 64 and show an error in the app.
