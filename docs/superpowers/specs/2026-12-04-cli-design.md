# Standalone Espresso CLI

> Historical standalone design; superseded by the unified-session design and plan.

Approved intent: let shell commands and agent hooks keep a Mac awake and release
keep-awake when work finishes, without connecting to the menu bar application.

Commands: `run`, `start`, `stop`, and plain-text `status`.
`start` creates an active background session; `stop` releases its assertion and
ends it. Neither asks macOS to sleep immediately. No `--json` option.
`run -- command args...` owns a session until the child exits and preserves its exit
status. Named sessions (`--id NAME`) allow independent jobs; `start` and controls
default to `default`, `run` uses a generated ID, and bare `status` lists sessions.

Implementation decisions: add a separate lowercase `espresso` Swift executable,
reuse the project's macOS 13+ floor, and add no dependencies. Each session owns an
IOKit idle-system-sleep assertion. A private per-user Unix socket supports controls
and acknowledgments; this connects CLI processes only, never the menu bar app.
The CLI does not change the system-global lid-block setting, which has no safe
independent ownership. GUI and other apps' assertions remain independent.

Alternatives: controlling the GUI would share state but require a running GUI and
app IPC. Independent CLI processes keep hooks usable without the app. The accepted
approach is independent sessions; the tiny session process is necessary because
an IOKit assertion ends when its owning process exits.

Failure behavior: invalid arguments fail before power changes; repeated stop is
safe; concurrent starts for the same ID cannot create duplicate owners; stale
sockets can be reclaimed under an exclusive lock. Signals, duration expiry, and
child completion release assertions. Run cancellation forwards signals to the
child process group and bounds termination time. No interactive dialogs.
