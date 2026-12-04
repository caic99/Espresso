# Unified Espresso Session Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans, with tests before implementation.

**Goal:** Make the app, launch arguments, and CLI control one shared set of sessions.
**Architecture:** The app owns assertions and lid blocking; CLI clients use bounded
Unix socket requests. Run wrappers retain command/signal handling and token-based
cleanup, while the app watches owner process identities.
**Tech Stack:** Existing Swift/AppKit/IOKit and Darwin transport; no dependencies.
**Spec:** docs/superpowers/specs/2026-12-04-unified-session-design.md

## Global Constraints

- Four public commands; plain status; preserve run exit codes and terminal handling.
- Start/restart updates shared state; bare stop and the GUI stop action clear all.
- Menu settings govern display/lid behavior; one app owns global lid settings.
- No dialogs for hook failures; custom runtime instances never change global lid settings.

## Review Focus

- Duplicate app launches cannot clear the active owner's lid flag.
- Old run completion cannot stop a replacement session; dead owners release assertions.
- GUI stop cancels runs, and named completion preserves other jobs.
- A slow IPC client must not block the menu or power callbacks.
- A broken/missing app must fail clearly rather than silently use an older executable.

### Task 1: Shared session model and command normalization

Files: Command.swift; SharedSessions.swift; shared model/parser tests.
Interface: start/stop/begin/finish/check/tick and aggregate SessionSnapshot.
- [x] Write failing tests for shared start/stop, named lifetimes, ownership, expiry, and legacy aliases.
- [x] Implement the model and normalize legacy launch flags.
- [x] Run unit tests and inspect results.

### Task 2: One app owner and command routing

Files: AppSessionServer.swift; Runtime.swift; Transport.swift; app main.swift,
AppDelegate.swift, KeepAwake.swift; Package.swift.
Interface: AppSessionServer.apply snapshot callback, menu start/stop; CLIRuntime app routing.
- [x] Add failing integration cases for app argument dispatch and shared ownership.
- [x] Implement asynchronous request reading with main-thread mutations and acknowledgments.
- [x] Route menu actions, legacy flags, and CLI commands through the same server.
- [x] Remove independent CLI assertion owners; preserve run process-group handling.
- [x] Run unit and lifecycle suites.

### Task 3: Documentation, packaging, verification

Files: README.md; CI; integration tests.
- [x] Document unified behavior, open -n examples, absolute CLI paths, and concurrency.
- [x] Build/sign bundle; test direct binary, helper, open arguments, and installed path lookup.
- [x] Obtain independent review; fix verified findings and rerun affected suites.

## Verification

- 11 unit tests pass, including injected repeated-cleanup failures and effective
  lid policy after removing a forced session.
- 18 integration tests pass against the signed app, including app arguments,
  legacy flags, open -n, shared PID/assertion ownership, concurrent starts,
  replacement tokens, dead owners, terminal signals, and nonblocking IPC.
- The prefix installer creates a complete signed app and executable link; an
  isolated smoke run locates the installed bundle without an app-path override.
- Plist validation, deep code-signature verification, shell syntax checks, and
  README/help comparison pass.
- Independent review found two lid-policy/release issues; both were fixed and
  covered by new unit tests before the full suites passed again.
- Live global lid transitions were intentionally not exercised: the user's
  existing installed app currently holds an active session and lid block.
