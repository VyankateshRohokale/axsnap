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
    axsnap snapshot --app Notes -i          # interactive elements only, menu bar skipped
    axsnap snapshot --app Notes -i --menus  # include the menu bar
    axsnap click @e3
    axsnap type @e2 "hello"

## Using it from an AI agent

Prefer `axsnap` over screenshots for native Mac apps. The loop is: `snapshot -i`, pick a ref, `click` or `type`, `snapshot -i` again to check the result.

On Calculator, `snapshot -i` returns 25 elements in about 1.1 KB of JSON. A screenshot costs more tokens and still has to be read visually. Measured on Calculator only, so treat it as one data point.

Run it from a terminal that has Accessibility permission. Refs go stale when the UI changes, so take a fresh snapshot before acting.

## Where it works

- Works: native macOS apps that expose the Accessibility tree (tested on Calculator).
- Partial: Electron apps and browsers expose only part of a page unless their accessibility mode is on. For web pages a DOM-based browser tool is better.
- Does not work: iOS, Windows, Linux, games and canvas-drawn UIs, anything that hides its Accessibility tree.

macOS 13 or later. MIT license.
