# Unified app and CLI sessions

User request: route CLI commands through the app executable and let both interfaces
control the same keep-awake state. Keep start, stop, run, and plain-text status.

The menu bar app is the sole assertion and lid-block owner. CLI processes send
acknowledged commands over a private Unix socket, starting the app when needed.
The app binary dispatches arguments to the same CLI runtime before creating UI;
no arguments opens the menu bar app. `open -n Espresso.app --args start/stop` works
whether the owning app is already running. Direct execution provides terminal
output and child exit codes. Legacy --activate is an alias for start, including
its per-session lid flags.

Default start creates/restarts the menu's default session. Named jobs remain
supported, with the menu reflecting their combined lifetime. Bare stop and the
menu stop action end all sessions; stop --id ends only that session. Run reserves
an ID, then uses a token so an old completion cannot end a replacement session.
The app detects dead run owners and releases their sessions. Menu duration changes
update the default session; display and lid preferences govern the shared assertion.

One app owns the global lid flag, retaining existing setup and cleanup safeguards.
Hook errors return nonzero without opening dialogs. Isolated custom runtime
instances never change global lid settings. Socket I/O runs off the main thread;
all session and UI changes execute on the main thread.

Alternatives considered: retain independent CLI owners (rejected by user), or
make the GUI an observer of a separate daemon (adds a second authority and a
privileged lid lifecycle). One app owner directly reuses its existing lifecycle.
