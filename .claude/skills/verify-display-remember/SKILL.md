---
name: verify-display-remember
description: Drive the real Display Remember macOS app and its CLI in an isolated copy with simulated displays, and capture evidence. Use to prove a change to the app, menu bar, settings, saved layouts, restore, auto-restore, or CLI works, or to reproduce a bug in them.
---

# Verify Display Remember

`scripts/verify` runs a copy of the app with its own bundle ID, home folder, and preferences. A fake engine answers for `displayplacer`, so a restore changes a text file and not the user's displays. The user's installed app can keep running.

Run everything from the repository root:

```sh
V=.claude/skills/verify-display-remember/scripts/verify
$V run restore-layout
```

`run` builds the app, launches it, executes the recipe from `features/`, captures evidence, and cleans up. Pick the features your change touches from [features/README.md](features/README.md).

## Launch

`$V launch` makes a debug build, which replaces `dist/Display Remember.app`. Pass an app path to skip the build, for example `$V launch "/Applications/Display Remember.app"`. It prints `ready pid=N` once the app has listed the displays.

One instance runs per checkout. Windows open on the user's screen and may take focus. While any app is full screen, macOS hides every menu bar item, so the recipes that use the menu fail.

## Doctor

Run `$V doctor` when anything looks wrong. It changes nothing and prints a fix for each failure.

Driving the app needs Accessibility and Screen Recording permission for the app that hosts the agent. Ask the user to grant them in System Settings, under Privacy & Security, then restart that app.

## Drive

Run `$V` for the full command list. Start with `$V ui tree` to see roles and names, then press by name:

```sh
$V ui press AXButton "Save Current Layout"
$V ui wait "Saved “Desk”"
```

- Add `-w "Display Remember"`, `-w "Display Remember Settings"`, or `-w menu` when a name appears in more than one window.
- Use `$V drift` to simulate a rearranged desk. It needs two connected displays.
- Use `$V cli` for the CLI. Never run the bundled binary or `displayplacer` directly, because they change the real displays.
- Do not press **Open Displays Settings** or the folder button. They open System Settings and Finder for the user.

## Evidence

`$V capture NAME` writes to `dist/verify/evidence/NAME/`, which Git ignores:

- `ui.txt`, `engine-calls.jsonl`, `preferences.txt`, and saved profiles, with hardware IDs redacted.
- `window-N.png`, which is **not** redacted and shows partial serial numbers. Do not attach it to an issue or pull request. For public images, run the app with `--render-demo FILE`.

A proof shows the action, the resulting status, and the side effect: the profile file, the preference, or the number from `$V applied`. `--render-demo` draws fictional data and proves nothing about behavior.

The simulation cannot cover unplugging a display, waking the Mac, mirroring, or resolution changes. List those as manual checks in your report, and do not claim them.

## Cleanup

`$V cleanup` stops the instance that `launch` started, deletes its home and preferences, and warns if the real displays changed. It keeps the evidence and is safe to run twice.
