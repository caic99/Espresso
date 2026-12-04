import Foundation
import Darwin

private var pendingSignal: sig_atomic_t = 0

public enum CLIRuntime {
    public static let help = """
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
    """

    public static func run(arguments: [String]) -> Int32 {
        let command: CLICommand
        do { command = try CLICommand.parse(arguments) }
        catch { writeError(error); return 2 }
        do {
            if command == .help { print(help); return 0 }
            let directory = try RuntimeDirectory()
            switch command {
            case .help: break
            case .start:
                try ensureApp(directory)
                print(try request(arguments, directory: directory))
            case .stop(let id):
                print(try directory.request(arguments.joined(separator: "\t"), id: AppSessionServer.endpointID)
                      ?? (id.map { "\($0): stopped" } ?? "All sessions stopped."))
            case .status(let id):
                print(try directory.request(arguments.joined(separator: "\t"), id: AppSessionServer.endpointID)
                      ?? (id.map { "\($0): stopped" } ?? "No active sessions."))
            case .run(let name, let command):
                try ensureApp(directory)
                let id = name ?? "run-\(getpid())-\(UUID().uuidString.prefix(8))"
                return try runCommand(id: id, command: command, directory: directory)
            }
            return 0
        } catch { writeError(error); return 1 }
    }

    private static func writeError(_ error: Error) {
        FileHandle.standardError.write(Data("espresso: \(error)\n".utf8))
    }

    private static func request(_ arguments: [String], directory: RuntimeDirectory) throws -> String {
        guard let response = try directory.request(arguments.joined(separator: "\t"), id: AppSessionServer.endpointID) else {
            throw CLIError("The Espresso app is no longer running.")
        }
        return response
    }

    private static func ensureApp(_ directory: RuntimeDirectory) throws {
        if let hello = try directory.request("hello", id: AppSessionServer.endpointID) {
            guard hello == AppSessionServer.greeting else { throw CLIError("The running Espresso app needs an update.") }
            return
        }
        let executable = try appExecutable()
        let process = Process()
        process.executableURL = executable
        process.arguments = ["__app"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let hello = try directory.request("hello", id: AppSessionServer.endpointID) {
                guard hello == AppSessionServer.greeting else { throw CLIError("Unsupported Espresso app control protocol.") }
                return
            }
            if !process.isRunning {
                // A simultaneous client may have launched the winning app.
                usleep(50_000)
                if try directory.request("hello", id: AppSessionServer.endpointID) == AppSessionServer.greeting { return }
                throw CLIError("Espresso could not start at \(executable.path). Open the app to check its installation.")
            }
            usleep(20_000)
        }
        throw CLIError("Espresso did not become ready. Check the app at \(executable.path).")
    }

    private static func appExecutable() throws -> URL {
        let files = FileManager.default
        if let override = ProcessInfo.processInfo.environment["ESPRESSO_APP_PATH"] {
            let app = URL(fileURLWithPath: override).appendingPathComponent("Contents/MacOS/Espresso")
            guard files.isExecutableFile(atPath: app.path) else { throw CLIError("Invalid ESPRESSO_APP_PATH: \(override)") }
            return app
        }
        if var path = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() {
            while path.path != "/" {
                if path.pathExtension == "app" {
                    let executable = path.appendingPathComponent("Contents/MacOS/Espresso")
                    if files.isExecutableFile(atPath: executable.path) { return executable }
                }
                path.deleteLastPathComponent()
            }
        }
        for app in [files.currentDirectoryPath + "/build/Espresso.app", "/Applications/Espresso.app"] {
            let executable = URL(fileURLWithPath: app).appendingPathComponent("Contents/MacOS/Espresso")
            if files.isExecutableFile(atPath: executable.path) { return executable }
        }
        throw CLIError("Espresso.app was not found. Install the app or run ./make-app.sh first.")
    }

    private static func runCommand(id: String, command: [String], directory: RuntimeDirectory) throws -> Int32 {
        let token = UUID().uuidString
        _ = try request(["begin", id, token, String(getpid())], directory: directory)
        defer { _ = try? request(["finish", id, token], directory: directory) }
        FileHandle.standardError.write(Data("Espresso session: \(id)\n".utf8))
        pendingSignal = 0
        let oldINT = signal(SIGINT) { pendingSignal = $0 }
        let oldTERM = signal(SIGTERM) { pendingSignal = $0 }
        let oldHUP = signal(SIGHUP) { pendingSignal = $0 }
        defer {
            signal(SIGINT, oldINT)
            signal(SIGTERM, oldTERM)
            signal(SIGHUP, oldHUP)
        }
        let child = try CommandProcess(arguments: command, sessionID: id)
        var cancellationStarted: TimeInterval?
        var signalExit: Int32?
        var nextCheck: TimeInterval = 0
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            if pendingSignal != 0 {
                let value = pendingSignal
                pendingSignal = 0
                signalExit = 128 + value
                _ = try? request(["finish", id, token], directory: directory)
                child.sendSignal(value)
                cancellationStarted = cancellationStarted ?? now
            }
            if let code = child.exitCode() {
                let shellCancelled = [128 + SIGHUP, 128 + SIGINT, 128 + SIGTERM].contains(code)
                if cancellationStarted != nil || child.terminatingSignal != nil || shellCancelled { child.sendSignal(SIGKILL) }
                return signalExit ?? code
            }
            if let cancellationStarted {
                if now - cancellationStarted >= 3 { child.sendSignal(SIGKILL) }
            } else if now >= nextCheck {
                let state = try? request(["check", id, token], directory: directory)
                if state != "active" {
                    child.sendSignal(SIGTERM)
                    cancellationStarted = now
                }
                nextCheck = now + 0.2
            }
            usleep(20_000)
        }
    }
}
