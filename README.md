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

The standalone `espresso` CLI works without the menu bar app. Build and install:

```bash
./install-cli.sh                 # installs to ~/.local/bin/espresso
./install-cli.sh /usr/local      # optional installation prefix; needs write access
```

Add the installation prefix's `bin` directory to your `PATH`. You can also run
`.build/release/espresso` directly after `swift build -c release --product espresso`,
or use `Espresso.app/Contents/Helpers/espresso` from a built app bundle.
For an app installed in `/Applications`, call the bundled CLI directly or link it
into your PATH:

```bash
/Applications/Espresso.app/Contents/Helpers/espresso --help
mkdir -p ~/.local/bin
ln -s /Applications/Espresso.app/Contents/Helpers/espresso ~/.local/bin/espresso
```

The link continues to use the bundled CLI when you replace the app with an update.
Add `~/.local/bin` to your `PATH` if needed.

The GUI's Swift package product is named `EspressoApp` to avoid a filename collision
with `espresso` on macOS; the app bundle is still named `Espresso.app`.

### Command-line help

Run `espresso --help` (or `espresso help`) to see the available commands:

```text
Usage: espresso COMMAND [options]

  start [minutes] [--id NAME]   Start an active background session
  stop [--id NAME]              End a session (safe to repeat)
  status [--id NAME]            Show plain-text session status
  run [--id NAME] -- CMD [ARG]  Keep awake until CMD exits

start and controls use ID 'default'. run generates an ID if omitted;
status without --id lists all live CLI sessions. Use --id to control a run.
start keeps awake; stop releases keep-awake and ends the session.
The display may sleep; CLI sessions do not change lid-close behavior.
Exit codes: 0 success, 1 operation failed, 2 usage error; run returns CMD's code.
```

| Command | Behavior |
| --- | --- |
| `espresso start [minutes]` | Create an active background session, optionally timed. |
| `espresso stop` | End the session; safe to repeat. |
| `espresso status` | List all live CLI sessions as plain text. |
| `espresso run -- command args...` | Keep awake until the command exits, then clean up. |

`start` and controls use the session ID `default`. Pass `--id NAME` to any command
to target an independent session. IDs contain 1–40 ASCII letters, digits,
underscores or hyphens. Starting an existing ID fails rather than replacing it.
`start` keeps the Mac awake until `stop`, expiry, or process termination releases
its assertion and ends the session. `status --id NAME` shows `stopped` when that
session is absent. There is no JSON output option.

Wrap a command for automatic cleanup, including a nonzero exit or Ctrl-C:

```bash
espresso run -- make test
espresso run --id build -- sh -c 'make && make test'
```

`run` generates an ID when omitted and prints it to stderr; the wrapped command's
stdin, stdout and stderr stay connected. It returns the command's exit code
(`128 + signal` when terminated by a signal). The child receives its ID in
`ESPRESSO_SESSION_ID`, so it can inspect its session with
`espresso status --id "$ESPRESSO_SESSION_ID"`.
Stopping a `run` session also terminates its command process group, with forced
cleanup if it ignores termination.

For separate agent hook commands:

```bash
# Job-start hook (use a unique ID if jobs can overlap):
espresso start --id agent-job

# Job-completion hook: release keep-awake and end the session:
espresso stop --id agent-job
```

Use an absolute path to `espresso` in hooks whose environment has a limited
`PATH`. CLI control commands return 0 on success, 1 on operational failure,
and 2 on invalid arguments. `stop` releases Espresso's assertion;
it does not request immediate sleep. Other CLI sessions and other applications
can continue holding the Mac awake.

CLI sessions prevent **idle system sleep**, allowing the display to sleep. They
**do not block lid-close sleep** or change `pmset disablesleep`: that setting is
system-wide and cannot be safely owned by independent GUI and CLI sessions.
If the menu bar app is already keeping the Mac awake or blocking lid sleep,
CLI commands do not override it. Use the app for lid-close blocking.

Session control uses a private Unix socket in `/tmp/espresso-<uid>`; no network
port or GUI connection is needed. `ESPRESSO_RUNTIME_DIR` can select another short,
absolute, user-owned directory with permissions `0700`. Each session has a small
background owner process; quitting a terminal does not end a `start` session.
Use `stop` or a timed `start` to end it. After a crash, macOS automatically releases
the process's assertion, and the next `start` can reclaim the stale endpoint.
Persistent `.lock` files are harmless and are kept to serialize concurrent starts.

### Legacy GUI launch arguments

`--activate [minutes]` starts a session at launch:

```bash
open build/Espresso.app --args --activate 30   # keep awake for 30 minutes
open build/Espresso.app --args --activate      # keep awake indefinitely
open build/Espresso.app --args --activate --no-block-lid   # session without the lid block
open build/Espresso.app --args --activate --block-lid      # force the lid block even if unchecked
```

Verify what Espresso is holding:

```bash
pmset -g assertions | grep Espresso
pmset -g | grep -E "sleep|SleepDisabled"
```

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
