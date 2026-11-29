# Soglia

[![CI](https://github.com/cpibia/Soglia/actions/workflows/ci.yml/badge.svg)](https://github.com/cpibia/Soglia/actions/workflows/ci.yml)

A native macOS menu bar app that keeps the battery below a charge limit, as a lighter replacement for AlDente.

## Why

Lithium batteries wear faster when they sit at a high charge and when they are warm. A Mac that lives on its adapter spends most of its life at 100%. Third-party limiters solve this by toggling charging through the SMC from a helper; when the helper stops (an update, a crash, the Mac asleep) the battery charges to 100% again.

Recent macOS versions ship their own charge limit, enforced by PowerUIAgent and the SMC firmware, which keeps working while the Mac sleeps or is shut down. Soglia builds on it: it writes the limit macOS enforces, checks that it stays in place, and adds only what macOS does not do.

## Features

- **Charge limit, enforced by macOS.** Any value from 20% to 100%, set from the menu bar or by dragging the marker on the bar in the settings window. The limit is written to `com.apple.smartcharging.topoffprotection` and announced to PowerUIAgent, so it holds while the Mac sleeps, is shut down, or Soglia is not running.
- **Limit watchdog.** Every 20 seconds sogliad compares what macOS stores and what PowerUIAgent reports with the chosen limit, and rewrites it when something changed it. Each restore is logged.
- **Discharge to the limit.** When the battery is above the limit with the adapter connected, sogliad cuts the adapter through the SMC (`CHIE`) so the Mac runs on battery until it reaches the limit. The adapter is reconnected before sleep, on shutdown and when the daemon exits.
- **Heat protection.** Charging pauses while the battery is above a chosen temperature (30 to 45 °C) and resumes 2 °C below it.
- **One-off top up.** Charges to 100% once, for a day away from a socket; the limit returns when the adapter is unplugged above 95% or after 24 hours.
- **Battery history and wear.** One sample a minute for 7 days and one capacity and cycle snapshot a day, shown as charts with the cycles per day.
- **Event log and diagnostics.** What sogliad did and why, and the raw values it works from, copyable in one click.
- **Menu bar only.** No Dock icon; the settings open in their own window.

## Architecture

```
┌────────────────────┐   /var/run/soglia.sock   ┌────────────────────────────┐
│  SwiftUI app       │ ◀──────────────────────▶ │  sogliad (Swift, root)     │
│  menu bar + window │      one JSON line       │  launchd daemon            │
└────────────────────┘                          │  ├─ macOS charge limit     │
┌────────────────────┐                          │  ├─ SMC adapter control    │
│  soglia (CLI)      │ ◀──────────────────────▶ │  ├─ sleep and power events │
└────────────────────┘                          │  └─ history and events     │
                                                └────────────────────────────┘
```

- **Daemon (`sogliad`)**: runs as root under launchd, from `/Library/Application Support/Soglia`. Reads the battery from IOKit and the SMC, decides with a pure `ChargePolicy`, and stores settings, history and events in the same folder.
- **CLI (`soglia`)**: the same binary, linked in `/usr/local/bin`. `status`, `limit <n>`, `topup [on|off]`, `events`, `diagnostics`, `reset`, `version`.
- **App**: native SwiftUI and AppKit, menu bar item plus settings window. It talks to the daemon only through the socket, which is readable by the admin group.

## Build and install

Requires an Apple silicon Mac running a macOS version with the built-in charge limit (developed on macOS 27), and the Command Line Tools (`xcode-select --install`); Xcode is not needed.

```
scripts/update.sh
```

It builds the app and the daemon, packages them in `dist/Soglia-<version>.pkg` and installs the package (asks for the admin password once). Run it again after any change; settings and history are kept.

Close AlDente or any other charge limiter first: two programs driving the SMC fight over the adapter.

To remove Soglia, which also reconnects the adapter and turns the macOS limit off:

```
sudo scripts/uninstall.sh          # keeps settings, history and logs
sudo scripts/uninstall.sh --purge  # deletes them too
```

## Development

```
cd app
swift build
swift test
```

`swift test` needs the Swift Testing macros, which ship with Xcode but not with every Command Line Tools release. If the test build fails with "plugin for module 'TestingMacros' not found", run it with Xcode's toolchain:

```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

The policy that decides when to discharge, pause for heat or end a top up lives in `SogliaKit` and is covered by tests. Logs are in `/Library/Logs/Soglia/sogliad.log`.

## Disclaimer

Soglia runs a root daemon that writes to the SMC and changes how the Mac charges. It relies on undocumented interfaces (SMC keys, the PowerUI framework) that Apple can change in any macOS update. It is provided as is, without warranty: use it at your own risk.

## License

[MIT](LICENSE)
