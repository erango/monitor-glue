# Monitor Glue

**Your windows go back where they belong when you plug your monitor back in.**

[![Latest release](https://img.shields.io/github/v/release/erango/monitor-glue?label=download)](https://github.com/erango/monitor-glue/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
[![MIT License](https://img.shields.io/github/license/erango/monitor-glue)](LICENSE)
[![Buy me a coffee](https://img.shields.io/badge/Ko--fi-buy%20me%20a%20coffee-29abe0?logo=kofi&logoColor=white)](https://ko-fi.com/erango)
[![AlternativeTo](https://img.shields.io/badge/AlternativeTo-listed-0d6efd)](https://alternativeto.net/software/monitor-glue/about/?utm_source=badge&utm_medium=referral)

<p align="center">
  <img src="docs/demo.gif" width="720" alt="Unplug the monitor and macOS piles every window onto the laptop; plug it back in and Monitor Glue puts each window back in its place">
</p>

## The problem

You work from home on one monitor and from the office on another. Every time you unplug,
macOS piles every window onto the laptop screen. Plug back in, and nothing goes back — macOS
only half-remembers the *last* display you used. So you drag and resize the same windows,
every morning.

Monitor Glue remembers where each window lived, **separately for each monitor you use**, and
puts them back — right monitor, right position, right size — the moment you reconnect.

## What it does

- **Remembers per monitor.** Home and office layouts are kept apart and never overwrite each
  other.
- **Remembers the laptop screen too.** Unplug and your windows go back to where you had them on
  the built-in display, not wherever macOS dropped them. Windows you keep on the laptop while a
  monitor is connected are remembered as well.
- **Reopens apps where they were.** Quit an app and open it again, and its windows go back to
  where you left them instead of wherever macOS decides to open them.
- **Restores automatically** when a monitor connects, when you open the lid, when the Mac wakes,
  and when you unlock. If you plug in at the lock screen, it waits and places everything the
  moment you unlock.
- **Respects your changes.** Resize a window on the monitor and that becomes its new place.
  Drag a window to the laptop screen and it stays there — it won't be yanked back.
- **Works at shared desks.** If you sit at a different desk every day and the monitors are the
  same model, a desk you have never used starts from the layout of the last one you used. Each
  desk then keeps its own layout, and the manager groups them under the monitor model. Turn
  it off with **Recognize Monitors by Model** in the menu.
- **Leaves the apps you name alone.** Right-click an app in the manager and choose
  **Don't Move Windows**. Its position is still remembered, but its windows are never moved;
  choose it again to hand the app back.
- **Copes with stubborn apps.** Some apps refuse certain sizes (Slack has a minimum width);
  Monitor Glue takes what the app allows instead of fighting it.
- **Stays out of the way.** A menu-bar app with no Dock icon. A manager window shows every
  remembered monitor, app and window, and lets you forget any of them. Pick the menu-bar icon
  that stands out in your menu bar: a glue bottle, a pinned window, or a monitor.

<p align="center">
  <img src="docs/screenshots/menu.png" width="355" alt="Monitor Glue menu-bar menu">
  <img src="docs/screenshots/manager.png" width="460" alt="Remembered monitors and windows">
</p>

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask erango/tap/monitor-glue
```

Or download `MonitorGlue.zip` from the [latest release](https://github.com/erango/monitor-glue/releases/latest),
unzip it, and drag **MonitorGlue.app** to your Applications folder.

Then open it and grant **Accessibility** access when asked (System Settings → Privacy &
Security → Accessibility). This is the only permission it needs.

Requires macOS 14 Sonoma or later. The app is signed with a Developer ID and notarized by Apple,
and keeps itself up to date: choose **Check for Updates…** in the menu, or let it check
automatically. When an update is waiting, a red dot appears on the menu-bar icon and the menu
offers it at the top — no window pops up while you work.

## Privacy

No analytics, no accounts, and no data leaves your Mac. The only network request is the update
check: Monitor Glue asks GitHub whether a newer version exists. It asks your permission before
checking automatically, sends no information about your system, and you can switch it off in the
menu at any time. Accessibility is used to read and set the position and size of other apps'
windows — never their contents. Everything else stays on your Mac:

| What | Where |
|---|---|
| Remembered layouts | `~/Library/Application Support/MonitorGlue/layouts.json` |
| Activity log (for troubleshooting) | `~/Library/Application Support/MonitorGlue/monitor-glue.log` |

## How it works

- **Monitors are identified by their hardware UUID**, not their macOS display ID (which changes
  on every reconnect). The set of attached external displays forms the key a layout is saved
  under — so a home monitor and an office monitor never share a layout. Each layout
  covers every window, on the monitors and on the laptop screen; with no monitor attached, the
  built-in display gets a layout of its own.
- **A set of monitors never seen before is matched by model.** If an earlier layout has the
  same monitor models at the same resolutions, the new one starts as a copy of the most recent
  such layout. Two identical monitors are told apart by position, left to right. A known set of
  monitors always matches by UUID first, so this never changes a layout you already have. Only
  the three most recent desks started this way are kept per model, unless you return to one
  or name it.
- **Windows are told apart by their window number**, which stays the same while the app runs,
  even on other Spaces. That keeps Spaces from mixing windows up: the Accessibility API only
  lists the windows on the Spaces being shown, so a window's position in the list changes when
  you switch Space. A window open on a hidden Space keeps its saved place, and is put back the
  moment you switch to its Space. After an app relaunches, windows are matched by title and
  order as before.
- **Positions are stored relative to the monitor's own origin.** macOS often brings a display
  back at a different place in its arrangement; relative coordinates still land correctly.
- **Windows are read and moved with the Accessibility API**, matched back to saved entries by
  title, then by position in the app's window list.
- **Restores retry for up to three minutes**, quickly at first. Right after a wake, apps can be
  unresponsive to Accessibility for a while, and some apps are still relaunching.
- **Why it isn't on the Mac App Store:** App Store apps must run in the App Sandbox, and the
  sandbox hides other apps' windows from the Accessibility API. We tested it: the sandboxed
  build was told it was trusted and then saw zero windows.

## Troubleshooting

- **Nothing is restored:** check Accessibility is on for Monitor Glue. If it looks on but the
  app still asks for access, reset it and grant again:
  `tccutil reset Accessibility com.erango.monitorglue`
- **Something behaved oddly:** choose **Report a Bug…** in the menu. It opens a GitHub issue
  with your setup filled in and shows the log in Finder, ready to attach. The log records every
  monitor change and, for each restore, which window matched which saved entry and the frame it
  got — skim it first, since it includes window titles.

## Build from source

Needs Swift 5.9+ (the Xcode Command Line Tools are enough).

```bash
./Scripts/make_cert.sh    # once: a stable local signing identity (see below)
./Scripts/bundle.sh       # builds dist/MonitorGlue.app
open dist/MonitorGlue.app
```

An ad-hoc-signed build gets a new code hash every time it's rebuilt, and macOS then quietly
drops its Accessibility permission. `make_cert.sh` creates a self-signed identity so local
rebuilds keep the permission.

`CONFIG=debug ./Scripts/bundle.sh` builds into `dist/debug/` with a development harness
compiled in (`MG_PREVIEW=menu`, `manager`, `diag`, and friends — see `DebugPreview.swift`).
Release builds leave all of it out.

## Contributing

Issues and pull requests are welcome — especially reports of apps or monitor setups that don't
restore correctly. Include the log and your macOS version.

## Support

Monitor Glue is free and MIT-licensed. If it saves you a few minutes every morning,
[buy me a coffee](https://ko-fi.com/erango) ☕

Another way to help, which costs nothing: a like on
[AlternativeTo](https://alternativeto.net/software/monitor-glue/about/) helps other people with the
same problem find it.

Made by [@erango](https://github.com/erango).
