# Change settings

Settings control the language, the Dock icon, login launch, and the check interval. Changes apply at once and survive a relaunch.

## Sub-features

- `settings-language` switches every label between English and Korean.
- `settings-dock` shows or hides the Dock icon.
- `settings-interval` changes how often auto-restore checks.

## How to get to it (user POV)

- Choose the gear button in the main window.
- Choose **Settings…** in the menu bar menu, or press `⌘,`.

## Driving it with verify

Preconditions: a fresh `verify launch`, which sets the language to English.

- **Dock icon.** The running process changes between `accessory` and `regular`.
- **Language.** Korean labels replace the English labels in the main window.

```bash
main="Display Remember"
settings="Display Remember Settings"
verify ui -w "$main" press AXButton "Settings…"
test "$(verify ui policy)" = accessory
verify ui -w "$settings" press AXCheckBox "Hide Dock icon"
sleep 1
test "$(verify ui policy)" = regular
test "$(verify prefs hideDockIcon)" = 0
verify ui -w "$settings" choose "Check interval" "10 seconds"
sleep 1
test "$(verify prefs pollingInterval)" = 10
verify ui -w "$settings" choose "Language" "한국어"
verify ui -w "$main" wait "연결된 모니터"
test "$(verify prefs language)" = ko
```

## Gotchas

- `verify ui` refuses **Launch at login**, because it registers a real login item.
- After a language change, element names change too. Use the names in `ko.lproj/Localizable.strings`.
