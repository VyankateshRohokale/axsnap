# axsnap

Read a macOS app's UI as JSON through the Accessibility API, then act on it by ref.
An agent gets a compact list of buttons and fields instead of screenshots, so each step costs far fewer tokens.

## Safety design

- **Source only.** No bundled binaries and no install script. You build it yourself.
- **No network code, no subprocesses, no clipboard, no screenshots.**
- `type` only works on text fields. Password fields are redacted in snapshots and refused by `type`.
- `click` and `type` check that the element still matches the snapshot and refuse if the UI changed.
- The ref cache lives in `~/.cache/axsnap/` with owner-only permissions.
- It never prompts for permission. It tells you what to grant.
- Snapshots can contain private text from your apps. Keep them out of public logs and uploads.

## Build

    swift build -c release
    .build/release/axsnap status

Grant your terminal access in System Settings > Privacy & Security > Accessibility.

## Use

    axsnap apps
    axsnap snapshot --app Notes -i
    axsnap click @e3
    axsnap type @e2 "hello"

macOS 13 or later. MIT license.
