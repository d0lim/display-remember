# Use the command line

The bundled CLI scans displays, saves profiles, previews a restore, and applies it.

## Sub-features

- `cli-scan` prints the connected displays as JSON.
- `cli-save` writes a profile and refuses to overwrite one.
- `cli-apply` previews by default and restores with `--execute`.

## How to get to it (user POV)

- Run `Display Remember.app/Contents/MacOS/display-remember`.

## Driving it with verify

Preconditions: two connected displays.

```bash
profile="$(verify profiles)/cli.json"
verify cli scan | python3 -I -c 'import json, sys; assert len(json.load(sys.stdin)) >= 2'
verify cli save "$profile" --name CLI
if verify cli save "$profile" --name CLI; then exit 1; fi
verify drift
verify cli apply "$profile" | grep "Preview only"
test "$(verify applied)" = 0
verify cli apply "$profile" --execute | grep "Layout restored and verified"
test "$(verify applied)" = 1
verify cli watch "$profile" --once | grep "Layout matches saved profile"
```

## Gotchas

- Run the CLI through `verify cli`. Called directly, the same binary changes the real displays.
- `scan` prints real serial numbers. Do not paste its output.
