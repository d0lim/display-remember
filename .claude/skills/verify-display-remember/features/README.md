# Feature map

Each file describes one feature from the user's side and holds its recipe. `verify run NAME` executes the `bash` blocks of `NAME.md` in order against a fresh launch, and stops at the first failing line.

- [save-layout](save-layout.md) covers saving, duplicate names, and blank names.
- [restore-layout](restore-layout.md) covers preview and restore from the window and the menu bar.
- [auto-restore](auto-restore.md) covers turning it on, a drift, and turning it off. It takes about a minute.
- [switch-layouts](switch-layouts.md) covers switching to the saved layout that matches the connected displays.
- [settings](settings.md) covers language, Dock icon, and check interval.
- [window-lifecycle](window-lifecycle.md) covers launch, close, and reopen.
- [recovery](recovery.md) covers refreshes that overlap or fail, deleted profiles, and a linked profile folder.
- [cli](cli.md) covers scan, save, apply, and watch.

Not mapped yet: profile import, the display details panel, and login launch.

## Writing a recipe

- Use four sections in this order: `Sub-features`, `How to get to it (user POV)`, `Driving it with verify`, `Gotchas`.
- Assert the visible status and its side effect.
- Write a negative check as `test -z "$(...)"` or `if ...; then exit 1; fi`. Bash ignores a failing `! command` under `set -e`.
- When a recipe fails because the app is wrong, keep the recipe and record the defect under `Gotchas`.
