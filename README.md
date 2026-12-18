# claude-awake

Keeps your Mac awake **with the lid closed** while Claude Code is working. It covers the
Claude desktop app, the VS Code extension, and the `claude` CLI. When Claude has been idle
for 15 minutes, it hands sleep back to macOS. A menu bar switch turns it on and off.

> Unofficial community tool. Not made by or affiliated with Anthropic.

## Why this is needed

Closing the lid forces sleep. `caffeinate`, Amphetamine-style apps, and the desktop app's
own keep-awake setting all block *idle* sleep only, so they stop working when you close
the lid. The only switch that stops lid-close sleep is `pmset disablesleep 1`. It needs
root, and leaving it on all the time drains your battery in your bag. So a small root
daemon turns it on only while Claude is busy.

## How it detects "Claude is working"

Every 30 seconds it finds each process whose executable is named `claude`. The desktop
app, the VS Code extension, and the CLI all run one. Then it adds up the CPU time of each
`claude` process and everything that process started (builds, tests, shells). The session
counts as working when either of these is true:

- the process tree used at least 2% of one core since the last check, or
- the session has a `caffeinate` child (the CLI and VS Code extension start one while a turn is running).

After the last sign of work it stays awake for 15 more minutes, then allows sleep again.

## Requirements

- macOS 13 (Ventura) or later, Apple silicon or Intel
- Xcode Command Line Tools, to build the menu bar app (`xcode-select --install`)
- An admin account (the installer needs `sudo` once)

## Install

```bash
git clone https://github.com/gracinting/claude-awake.git
```

```bash
cd claude-awake
```

```bash
sudo ./install.sh
```

This installs the background service, builds the menu bar app, copies it to
`/Applications/Claude Awake.app`, and sets it to start when you log in. Re-running it is
safe: it updates everything in place.

## Menu bar app

A cup icon in the menu bar shows the current state:

| Icon | Meaning |
|---|---|
| ☕ filled cup | On, and keeping the Mac awake because Claude is working |
| ☕ outline cup | On, waiting for Claude to start working |
| 🌙 moon | Off: the Mac sleeps normally |
| ⚠️ triangle | The background service isn't running (reinstall) |

Click it to see why, the lid and battery state, and how many Claude sessions are open.
**Keep Mac Awake While Claude Works** (⌘T) switches the feature on and off. The change
takes effect within about 2 seconds. Turning it off restores normal sleep right away,
even partway through a Claude task.

The app never needs admin rights. It reads the service's status file and writes
`on`/`off` to `/Library/Application Support/claude-awake/mode`, which the installer makes
owned by you. Quitting the app leaves the service running with its current setting.

## Usage limits (two accounts)

The menu also shows your Claude plan's usage limits for two accounts, **Company** and
**Personal**, and puts the higher 5-hour % next to the cup (☕ 55%). It turns orange at
75% and red at 90%.

```
Company  updated 2m ago
    5-hour    55%   resets in 4h 9m
    Weekly    52%   resets Sat 1:00 AM
Personal  updated 1h ago
    5-hour    12%   resets in 2h 30m
    Weekly    30%   resets Mon 9:00 AM
```

**How it gets the numbers.** Claude Code sends usage limits to
[status line](https://code.claude.com/docs/en/statusline) scripts after each reply
(`rate_limits.five_hour` / `seven_day`, for Pro, Max and Ultra plans). The installer adds a
small status line to each account's config folder. Each time Claude replies, the script saves
that account's numbers to `~/Library/Application Support/claude-awake/usage/`, and it also
shows them in your terminal's status line. Nothing reads your login tokens or calls
undocumented APIs.

| Account | Command | Config folder |
|---|---|---|
| Company | `claude` (also used by cmux, VS Code) | `~/.claude` |
| Personal | `claude-personal` | `~/.claude-personal` |

`claude-personal` is Claude Code with its own config folder, so it has its own login,
history and settings. Sign it in once:

```bash
claude-personal auth login
```

**Limits of this approach**
- Numbers update only while a terminal session for that account is running (the CLI, cmux
  or the VS Code extension). The menu shows the last known values and how old they are.
  If a window resets after the last update, the menu shows `—` instead of stale numbers.
- Desktop-app sessions don't run status lines, so they don't report.
- If you already had a status line, setup leaves it alone and says so.

To set this up without reinstalling everything, run `./usage/setup-usage.sh` (no sudo).

## Use

```bash
claude-awake status
```

```bash
claude-awake check
```

```bash
tail -f /Library/Logs/claude-awake.log
```

`status` shows what the daemon decided last. `check` is a 5-second dry run. It doesn't need
root and changes nothing.

## Settings

To change a setting, create `/etc/claude-awake.conf` (with `sudo`), then reinstall:

```sh
CPU_THRESHOLD=2      # % of one core that counts as "working"
IDLE_GRACE=900       # seconds to stay awake after the last activity
ALWAYS_WHILE_OPEN=0  # 1 = any open Claude session keeps the Mac awake
MIN_BATTERY=25       # on battery, allow sleep below this %
AC_ONLY=0            # 1 = only when plugged in
```

## Uninstall

```bash
sudo ./uninstall.sh
```

This removes the service, the menu bar app, and its login item. It also runs
`pmset -a disablesleep 0`, so normal lid-close sleep comes back.

## Caveats

- **Heat:** a Mac that is awake with its lid closed inside a bag can overheat. Leave it
  somewhere with airflow, or set `AC_ONLY=1`.
- **Sleep is system-wide:** while the daemon keeps the Mac awake, nothing sleeps,
  including any other apps that are open.
- **Network:** Claude still needs Wi‑Fi. If you walk out of range, the session stalls
  until you're back in range.
- If the daemon crashes, launchd restarts it, and the first thing it does is reset
  `disablesleep` to 0. If you ever want to reset it by hand: `sudo pmset -a disablesleep 0`.
