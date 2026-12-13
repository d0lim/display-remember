# Open and close windows

The app lives in the menu bar. Opening it shows the main window, and closing that window leaves the app running.

## Sub-features

- `window-close` keeps the app in the menu bar.
- `window-reopen` brings the window back from the menu bar.
- `window-launch` opens the main window and nothing else.

## How to get to it (user POV)

- Open the app, close its window, then choose **Show Window** in the menu bar menu.

## Driving it with verify

Preconditions: a fresh `verify launch`. Do not open Settings first.

```bash
at_launch=$(verify ui windows)
verify ui -w "Display Remember" press AXButton AXCloseButton
sleep 1
test -z "$(verify ui windows | grep -x '[0-9]* Display Remember')"
verify ui -w menu press AXMenuItem "Show Window"
sleep 1
verify ui windows | grep -x '[0-9]* Display Remember'
test -z "$(grep "Display Remember Settings" <<<"$at_launch")"
```

## Gotchas

- Version 0.6.0 fails `window-launch`, because its Settings window opens at every launch.
- The window list updates after the close animation, so wait before you read it.
