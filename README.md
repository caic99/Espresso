<img src="docs/icon.png" width="128" alt="Espresso icon">

# Espresso ☕

A tiny native macOS menu bar app that keeps your Mac awake — like `caffeinate`
or Amphetamine, minus everything you don't need.

**Built for the agent era** 🤖 — kick off a long agent run, close the lid,
and walk away. Espresso keeps the Mac awake with the lid shut, on AC or
battery, so your coding agents, builds, and SSH sessions are still working
when you get there.

![Espresso's menu, idle (left) and with a 2-hour session running (right)](docs/screenshot.png)

## Features

- **Native everything**: an `NSStatusItem` in the menu bar (steaming-cup SF
  Symbol while active) with a real `NSMenu` — no Dock icon, no windows,
  no Electron, no subprocesses. One ~1 MB binary.
- **Sessions**: keep the Mac awake indefinitely, or drag the slider to a
  timed session (15 min – 24 h; drag to preview, release to start — the menu
  stays open and the header flips to a live countdown). Timed sessions end
  themselves; the last slider position is remembered. The top item toggles
  the session (⌘C while the menu is open): "Keep Awake for 2h" when idle,
  "Deactivate" while running.
- **Honest status header**: while off it shows live "Display sleeps in … ·
  Mac in …" countdowns computed from your actual power settings — and names
  the apps (in a tooltip) if something else is holding the Mac awake. While
  on it shows the session countdown and the display policy.
- **Keep Display Awake** (checked by default): uncheck to let the display
  sleep while the system stays awake (`caffeinate -i` behavior). Remembered.
- **Block Lid-Close Sleep** (on by default once set up): while a session
  runs — on AC or battery — closing the lid doesn't sleep the Mac, so you
  can unplug and carry it without dropping agent runs, downloads, or SSH
  sessions. Needs a one-time, one-click setup; see the guardrails below.
- **English and Simplified Chinese**: follows your system language, with no
  setting to change (or pick a per-app language in System Settings →
  General → Language & Region).
- **Low Power Mode aware**: turning on Low Power Mode ends the running
  session — asking the Mac to conserve wins over keeping it awake.
  (Starting a session while Low Power Mode is already on still works.)

## Build & run

Requires macOS 13+ and the Xcode command line tools.

```bash
./make-app.sh
open build/Espresso.app
```

The bundle is ad-hoc signed. To start Espresso at login, add it in
System Settings → General → Login Items.

## Command line and agent hooks

The command line and menu bar app control the **same keep-awake sessions**.
Starting from either interface updates the menu. Stopping from either releases
Espresso's assertion and lid block when no other Espresso session remains.
The app launches automatically when a command needs it.

### Use the app directly

```bash
# App-launch commands, including when Espresso is already running:
open -n build/Espresso.app --args start 30
open -n build/Espresso.app --args stop

# Direct execution returns output and exit codes to your terminal:
build/Espresso.app/Contents/MacOS/Espresso status
build/Espresso.app/Contents/MacOS/Espresso run -- make test
```

Use `open -n` to deliver arguments through a fresh command process; macOS does
not pass new launch arguments to an existing instance with plain `open`.
The command process forwards to the one menu bar owner and exits. For `status`,
`--help`, and `run`, direct execution is preferable because `open` does not return
the command's terminal output or exit status.

For an app installed in `/Applications`, add a shortcut:

```bash
mkdir -p ~/.local/bin
ln -s /Applications/Espresso.app/Contents/MacOS/Espresso ~/.local/bin/espresso
espresso --help
```

Add `~/.local/bin` to your `PATH` if needed. The shortcut follows app updates.
The previous `Contents/Helpers/espresso` path continues to work and controls the
same app. There is no separate CLI keep-awake daemon.

To build and install from source:

```bash
./make-app.sh
./install-cli.sh                 # installs app and CLI under ~/.local
./install-cli.sh /usr/local      # optional prefix; needs write access
```

The installer places the app at `<prefix>/Applications/Espresso.app` and links
`<prefix>/bin/espresso` to its executable. The GUI's Swift package product is
`EspressoApp`; the thin CLI product is `espresso`, avoiding a case-insensitive
filename collision. Both use the same command implementation.

### Command-line help

Run `espresso --help` (or `espresso help`):

```text
Usage: espresso COMMAND [options]

  start [minutes] [--id NAME]   Start or update the menu bar app's session
  stop [--id NAME]              Stop all sessions, or only the named session
  status [--id NAME]            Show the menu bar app's shared session state
  run [--id NAME] -- CMD [ARG]  Keep awake until CMD exits

start uses ID 'default'; run generates an ID if omitted.
The menu reflects all sessions. Its stop action and bare stop end all jobs.
Display and lid settings follow the menu bar app's preferences.
start accepts --block-lid or --no-block-lid as a per-session override.
Legacy --activate [minutes] is an alias for start.
Exit codes: 0 success, 1 operation failed, 2 usage error; run returns CMD's code.
```

### Sessions and hooks

```bash
# Job-start hook:
espresso start

# Job-completion hook: release keep-awake and allow normal sleep:
espresso stop

# Or wrap a job for automatic completion and signal cleanup:
espresso run -- sh -c 'make && make test'
```

`start [minutes]` starts or updates the default session also used by the menu's
Keep Awake action. An omitted duration means indefinite. `stop` ends **all**
Espresso sessions, matching the menu's stop action. It is safe to repeat.
`status` reports the shared state as plain text, including the owning app PID
and actual lid/display policy; there is no JSON option.

For overlapping jobs, use distinct IDs:

```bash
espresso start --id build-a
espresso start --id build-b
espresso stop --id build-a       # build-b keeps the app awake
espresso status
espresso stop                    # ends every session
```

IDs contain 1–40 ASCII letters, digits, underscores or hyphens. Starting an
existing ID updates its duration; `run --id NAME` requires an unused ID.
The menu shows the combined lifetime: indefinite if any session is indefinite,
otherwise the latest expiry. Changing the menu duration updates the default
session; named jobs remain until stopped, expired, or completed.

`run` generates an ID when omitted and prints it to stderr. Its child inherits
stdin, stdout, and stderr, and receives `ESPRESSO_SESSION_ID`. The wrapper returns
the child's exit code (`128 + signal` for cancellation). Stop from the menu or CLI
also cancels a wrapped command. Completing an old run never stops a replacement
session. The app detects a crashed run wrapper and releases that run's session.
Quitting the app ends all sessions and cancels active wrappers.

CLI commands honor the menu's display and lid preferences. Thus a job can keep
running with the lid closed if **Block Lid-Close Sleep** is already set up.
`start --no-block-lid` suppresses lid blocking for that session;
`start --block-lid` requests it even if the preference is off. Setup still happens
through the menu; command-line hooks never open administrator dialogs.
`stop` requests normal sleep eligibility, not immediate system sleep. Other apps
may still hold the Mac awake.

Use an absolute executable path in hooks with a limited `PATH`. Commands return
0 on success, 1 on operational failure, and 2 on invalid arguments. `run` returns
its child's exit code. A failed lid-block release returns an error so a hook can
detect it; `status` shows whether the flag remains held.

### Legacy launch arguments

Existing launch syntax is an alias for the unified `start` command:

```bash
open -n build/Espresso.app --args --activate 30
open -n build/Espresso.app --args --activate --no-block-lid
open -n build/Espresso.app --args --activate --block-lid
```

### Runtime location

Control uses a private per-user Unix socket in `/tmp/espresso-<uid>`; no network
port is exposed. `ESPRESSO_APP_PATH` can select a specific app bundle when it is
not installed or adjacent to the executable. `ESPRESSO_RUNTIME_DIR` selects a
short, absolute, user-owned directory with permissions `0700`. Such custom
runtime instances are isolated and never modify global lid settings, preventing
them from interfering with the normal app's system-wide lid block. Persistent
`.lock` files are harmless and serialize app ownership after crashes.

## How it works

- Keeping awake is a single IOKit power assertion
  (`PreventUserIdleDisplaySleep`, or `PreventUserIdleSystemSleep` when the
  display is allowed to sleep) — exactly what `caffeinate` uses. It blocks
  *idle* sleep only and is released the instant the session ends.
- Lid-close sleep is a *forced* sleep no assertion can veto, so **Block
  Lid-Close Sleep** uses the root-only global flag `pmset disablesleep 1` —
  the same mechanism as Amphetamine Enhancer's Closed-Display Mode.

## Lid-block guardrails

The `SleepDisabled` flag is system-global and outlives the process, so
Espresso is strict about it:

- Engages only while a session is running; releases when the session ends,
  when the app quits, and when **Low Power Mode** turns on (enabling Low
  Power Mode ends the session). On battery the block stays armed by design —
  that's the unplug-and-carry case — so a lid-closed Mac in a bag keeps
  running until the session ends, you enable Low Power Mode, or the battery
  reaches the OS's critical-level forced shutdown. Timed sessions and Low
  Power Mode are your friends here.
- Espresso only sets the flag when it can also *clear* it unattended: it
  uses passwordless `sudo -n` and never shows a password dialog at release
  time, where it could go unanswered overnight.
- **One-time setup, no Terminal needed**: until it's set up, the menu item
  reads **Block Lid-Close Sleep…** (the ellipsis means clicking opens a
  dialog). Click it, then **Set Up…**, and approve the standard macOS
  administrator prompt once. Espresso installs a rule, just for your
  account, that lets it run *only* `pmset disablesleep 0` / `1` without a
  password. The rule is checked with `visudo` before it goes live, so a bad
  file can never break `sudo`. Choosing **Not Now** leaves the option off
  until you click it again. Prefer to do it yourself? This is the same rule:

  ```bash
  echo "#$(id -u) ALL=(root) NOPASSWD: /usr/bin/pmset disablesleep 0, /usr/bin/pmset disablesleep 1" | sudo tee /etc/sudoers.d/zz-espresso-lidsleep-$(id -u)
  ```

  To revoke it: `sudo rm /etc/sudoers.d/zz-espresso-lidsleep-$(id -u)`.

- If Espresso is killed un-cleanly while engaged, it clears the leftover
  flag at next launch; `sudo pmset disablesleep 0` (or a reboot) also
  restores normal lid behavior.
- While a session is active the menu checkmark shows the *actual*
  engagement state, so a failed engage is visible, never assumed.

## Notes

- Without the lid block, closing the lid sleeps the Mac (as with
  `caffeinate`). macOS clamshell mode (external display + AC + external
  keyboard/mouse) needs no software at all.
- The menu screenshot above is rendered from the app's own UI components;
  your menu may differ slightly by macOS version.

## License

MIT
