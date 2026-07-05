---
name: mac-lid-keepawake
description: Build or adapt a local macOS SwiftUI app that lets a MacBook keep working with the lid closed, restores sleep settings afterward, and turns the display off while closed. Use when a user asks for a Mac lid-closed keep-awake app, clamshell work tool, no-sleep utility, or wants this behavior packaged as a local app.
---

# Mac Lid Keep-Awake

Use this skill to create a small local macOS app for keeping a MacBook running while the lid is closed.

## What To Build

Create a SwiftUI `.app` with these behaviors:

- Two modes:
  - `开盖防睡眠`: normal temporary keep-awake.
  - `合盖继续工作`: lid-closed work mode.
- Lid mode:
  - Save current `pmset sleep` value before changing it.
  - Run `pmset -a disablesleep 1 sleep 0` with administrator privileges.
  - Detect lid state via `ioreg -r -k AppleClamshellState -d 4`.
  - When lid closes, run `pmset displaysleepnow` to turn the display/backlight off.
  - On stop, restore saved `sleep` value and run `pmset -a disablesleep 0`.
- UI:
  - One primary Start/Stop button.
  - Show system state: keep-awake, lid mode, display auto-off.
  - Explain that lock screen / black screen is normal and not failure.

## Preferred Implementation

Use the bundled app template:

```sh
cp -R assets/app-template "$WORKDIR/合盖继续工作工具"
```

Then build:

```sh
cd "$WORKDIR/合盖继续工作工具"
mkdir -p build/ModuleCache "合盖继续工作.app/Contents/MacOS" "合盖继续工作.app/Contents/Resources"
cp AppSource/Info.plist "合盖继续工作.app/Contents/Info.plist"
python3 AppSource/MakeIcon.py "合盖继续工作.app/Contents/Resources/AppIcon.icns"
/usr/bin/swiftc -parse-as-library -module-cache-path build/ModuleCache AppSource/KeepAwakeApp.swift -o "合盖继续工作.app/Contents/MacOS/合盖继续工作"
chmod +x "合盖继续工作.app/Contents/MacOS/合盖继续工作"
```

## Validation

After building, check:

```sh
plutil -lint "合盖继续工作.app/Contents/Info.plist"
file "合盖继续工作.app/Contents/MacOS/合盖继续工作"
pmset -g
pmset -g assertions
```

Successful lid mode should show:

- `SleepDisabled 1`
- `sleep 0`
- No long-running app-owned `PreventUserIdleDisplaySleep` assertion.

Recent lid-close testing should show no new:

```text
Entering Sleep state due to 'Clamshell Sleep'
```

## Safety

Always remind the user:

- This changes system power settings.
- The app must be stopped with `停止并恢复` after the task.
- Keep the Mac ventilated; do not run closed inside a bag.
