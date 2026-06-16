# mac-nosleep

Toggle **NoSleep mode** on macOS: keep the Mac awake, inspect state from one CLI, and optionally protect closed-lid MacBooks with fan/brightness handling and AC-only failsafes.

Built for Apple Silicon MacBooks running macOS Sequoia and later. Tested on M4 Pro.

## Features

- **Single CLI**: `nosleep on|off|toggle|status|doctor|run|logs|config|uninstall`
- **Exact `pmset` restore**: saves `pmset -g custom` to `~/.config/nosleep/pmset-before.txt` before enabling, then restores it on disable
- **Timed mode**: `nosleep on --for 2h`, `nosleep on --for 90m`, `nosleep on --until 23:30`
- **Process-bound mode**: `nosleep run -- make -j10` enables NoSleep only while the command runs
- **Closed-lid safety**: defaults to AC-only closed-lid operation and disables NoSleep if AC is removed while closed
- **Lid-close cooling**: optionally sets Macs Fan Control fans to 100% and dims the built-in display to 0%, then restores both
- **Doctor**: checks pmset, sudoers, scripts, LaunchAgent, Hammerspoon, Macs Fan Control, brightness, ioreg, and writable config/log dirs
- **Hammerspoon menu**: F6 toggle plus live state, timed actions, doctor, and logs

## Requirements

| Required | Notes |
|----------|-------|
| macOS 14+ | Sequoia recommended for fan control on M3/M4 |
| bash, git | Preinstalled on macOS |

| Optional | Used for |
|----------|----------|
| [Hammerspoon](https://www.hammerspoon.org/) | F6 hotkey + menu bar |
| [Macs Fan Control](https://crystalidea.com/macs-fan-control) 1.5.18+ | Closed-lid fan control |
| Homebrew | Install Hammerspoon: `brew install --cask hammerspoon` |

## Quick Start

```bash
git clone https://github.com/nixdivemask/mac-nosleep.git
cd mac-nosleep
chmod +x install.sh scripts/*
./install.sh --with-sudoers
nosleep doctor
```

Enter your password once when prompted for the sudoers install. If Hammerspoon is installed, reload its config and grant Accessibility if prompted.

## CLI

```bash
nosleep on                         # enable until manually disabled
nosleep on --ac-only               # closed-lid NoSleep only while on AC
nosleep on --for 2h                # auto-restore after 2 hours
nosleep on --for 90m               # auto-restore after 90 minutes
nosleep on --until 23:30           # auto-restore at clock time
nosleep off                        # restore pmset, fans, brightness, watcher
nosleep toggle                     # flip state
nosleep status                     # inspect current state
nosleep doctor                     # validate dependencies and install
nosleep run -- make -j10           # enable while command runs, then restore
nosleep logs                       # show recent log lines
nosleep config                     # print config path and contents
nosleep uninstall                  # clean removal
```

Existing `toggle-nosleep.sh` commands still work, but they delegate to `nosleep`.

## Status

`nosleep status` reports user-actionable state:

```text
NoSleep: ON
pmset disablesleep: 1
Watcher: running
Lid: closed
Power: AC Power
Battery: 84%
Fan backend: Macs Fan Control
Fan state: max
Brightness: 0%
Last event: lid_closed
Config: /Users/you/.config/nosleep/config
Log: /Users/you/.config/nosleep/nosleep.log
```

## Configuration

The first run creates `~/.config/nosleep/config`:

```bash
REQUIRE_AC_WHEN_CLOSED=true
DIM_ON_CLOSE=true
ENABLE_FAN_CONTROL=true
POLL_INTERVAL=2
REASSERT_INTERVAL=15
MAX_CLOSED_MINUTES=240
ENABLE_NOTIFICATIONS=true
```

State and logs live in `~/.config/nosleep/`. The `pmset` snapshot is stored at `~/.config/nosleep/pmset-before.txt` only while NoSleep is active.

## How It Works

1. `nosleep on` saves the exact current `pmset -g custom` output.
2. It applies no-sleep settings with `sudo pmset`.
3. It starts a per-user LaunchAgent watcher.
4. The watcher polls lid state with `ioreg`.
5. On lid close, it verifies AC if required, saves fan/brightness state, maxes fans, and dims brightness.
6. On lid open or `nosleep off`, it restores fan preset, brightness, watcher state, and the exact previous `pmset` settings.

## Hammerspoon

The installer writes `~/.hammerspoon/nosleep.lua` and appends:

```lua
require("nosleep")
```

The menu shows NoSleep state, lid, power, battery, watcher, fan state, and actions:

- Turn On / Turn Off
- Turn On for 1 Hour
- Turn On Until Morning
- Run Doctor
- Open Logs
- Toggle (F6)

If F6 does nothing, enable standard function keys in System Settings or press Fn+F6.

## Uninstall

```bash
nosleep uninstall
```

This disables NoSleep, unloads the LaunchAgent, removes installed scripts, removes the sudoers rule, removes the Hammerspoon module/block, and removes the optional compiled `brightness` helper. It asks before deleting user config/logs.

## Troubleshooting

| Issue | Fix |
|-------|-----|
| Toggle asks for password | Run `./install.sh --with-sudoers` |
| No menu bar icon | Reload Hammerspoon and check Accessibility permission |
| Fans do not change | Install Macs Fan Control or set `ENABLE_FAN_CONTROL=false` |
| Brightness does not dim | Run `nosleep doctor`; install/build of `~/bin/brightness` may have failed |
| Closed-lid mode disables itself | AC-only failsafe triggered; connect power or set `REQUIRE_AC_WHEN_CLOSED=false` |

Logs: `~/.config/nosleep/nosleep.log`

## License

MIT — see [LICENSE](LICENSE).
