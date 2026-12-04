import Foundation
import Darwin

/// A separate process group lets cancellation reach shell grandchildren too.
final class CommandProcess {
    let pid: pid_t
    private var result: Int32?
    private(set) var terminatingSignal: Int32?
    private var originalForegroundGroup: pid_t?

    init(arguments: [String], sessionID: String) throws {
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw CLIError("Cannot prepare command process.") }
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for value in [SIGINT, SIGTERM, SIGHUP, SIGPIPE] { sigaddset(&defaults, value) }
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var argv = arguments.map { strdup($0) } + [nil]
        var environment = ProcessInfo.processInfo.environment
        environment["ESPRESSO_SESSION_ID"] = sessionID
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var child: pid_t = 0
        let error = posix_spawnp(&child, arguments[0], nil, &attributes, &argv, &envp)
        guard error == 0 else {
            throw CLIError("Cannot run '\(arguments[0])': \(String(cString: strerror(error)))")
        }
        pid = child
        if isatty(STDIN_FILENO) == 1, tcgetpgrp(STDIN_FILENO) == getpgrp() {
            let original = tcgetpgrp(STDIN_FILENO)
            if Self.setForegroundGroup(child) {
                originalForegroundGroup = original
                // A fast reader can receive SIGTTIN before the handoff.
                _ = kill(-child, SIGCONT)
            }
        }
    }

    func exitCode() -> Int32? {
        if let result { return result }
        var status: Int32 = 0
        let waited = waitpid(pid, &status, WNOHANG | WUNTRACED)
        guard waited == pid else { return nil }
        if status & 0xff == 0x7f {
            // The terminal stopped the child's foreground group (Ctrl-Z).
            // Yield the terminal and stop the wrapper so the invoking shell
            // can manage the whole job, then hand it back on `fg`/SIGCONT.
            if let originalForegroundGroup, tcgetpgrp(STDIN_FILENO) == pid {
                _ = Self.setForegroundGroup(originalForegroundGroup)
            }
            _ = kill(getpid(), SIGSTOP)
            if originalForegroundGroup != nil, tcgetpgrp(STDIN_FILENO) == getpgrp() {
                _ = Self.setForegroundGroup(pid)
            }
            sendSignal(SIGCONT)
            return nil
        }
        // Darwin's wait status macros are not imported into Swift.
        let signal = status & 0x7f
        terminatingSignal = signal == 0 ? nil : signal
        result = signal == 0 ? (status >> 8) & 0xff : 128 + signal
        return result
    }

    func sendSignal(_ value: Int32) { _ = kill(-pid, value) }

    private static func setForegroundGroup(_ group: pid_t) -> Bool {
        let previous = signal(SIGTTOU, SIG_IGN)
        defer { signal(SIGTTOU, previous) }
        return tcsetpgrp(STDIN_FILENO, group) == 0
    }

    deinit {
        if let originalForegroundGroup, tcgetpgrp(STDIN_FILENO) == pid {
            _ = Self.setForegroundGroup(originalForegroundGroup)
        }
    }
}
