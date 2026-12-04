import Foundation
import Darwin

private var pendingSignal: sig_atomic_t = 0

public enum CLIRuntime {
    public static let help = """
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
            case .start(let id, let minutes):
                try start(id: id, minutes: minutes, directory: directory)
            case .serve(let id, let minutes):
                return try serve(id: id, minutes: minutes, command: nil, directory: directory)
            case .run(let name, let command):
                let id = name ?? "run-\(getpid())-\(UUID().uuidString.prefix(8))"
                FileHandle.standardError.write(Data("Espresso session: \(id)\n".utf8))
                return try serve(id: id, minutes: nil, command: command, directory: directory)
            case .status(let id):
                if let id {
                    print(try directory.request("status", id: id) ?? "\(id): stopped")
                } else {
                    let statuses = try directory.sessionIDs().compactMap { try directory.request("status", id: $0) }
                    print(statuses.isEmpty ? "No CLI sessions." : statuses.joined(separator: "\n"))
                }
            case .stop(let id):
                print(try directory.request("stop", id: id) ?? "\(id): stopped")
            }
            return 0
        } catch { writeError(error); return 1 }
    }

    private static func writeError(_ error: Error) {
        FileHandle.standardError.write(Data("espresso: \(error)\n".utf8))
    }

    private static func start(id: String, minutes: Int?, directory: RuntimeDirectory) throws {
        guard try directory.request("status", id: id) == nil else {
            throw CLIError("Session '\(id)' is already running.")
        }
        guard let executable = Bundle.main.executableURL else { throw CLIError("Cannot locate the espresso executable.") }
        let process = Process()
        process.executableURL = executable.resolvingSymlinksInPath()
        process.arguments = ["__serve", "--id", id] + (minutes.map { [String($0)] } ?? [])
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while ProcessInfo.processInfo.systemUptime < deadline {
            if !process.isRunning {
                let detail = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                throw CLIError(detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                               ? "Could not start session '\(id)'." : detail.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if let status = try directory.request("status", id: id),
               status.split(separator: " ").contains(Substring("pid=\(process.processIdentifier)")) {
                print(status)
                return
            }
            usleep(20_000)
        }
        process.terminate()
        throw CLIError("Starting session '\(id)' timed out.")
    }

    private static func serve(id: String, minutes: Int?, command: [String]?, directory: RuntimeDirectory) throws -> Int32 {
        let endpoint = try SessionEndpoint(directory: directory, id: id)
        let session = try Session(minutes: minutes, assertion: PowerAssertion(id: id))
        pendingSignal = 0
        let oldINT = signal(SIGINT) { pendingSignal = $0 }
        let oldTERM = signal(SIGTERM) { pendingSignal = $0 }
        let oldHUP = signal(SIGHUP) { pendingSignal = $0 }
        defer {
            signal(SIGINT, oldINT)
            signal(SIGTERM, oldTERM)
            signal(SIGHUP, oldHUP)
            session.stop()
            withExtendedLifetime(endpoint) {}
        }
        let child = try command.map { try CommandProcess(arguments: $0, sessionID: id) }
        if command == nil {
            // Startup failures have reached the parent's pipe. A ready daemon
            // must not retain the parent's stderr or any terminal descriptors.
            _ = dup2(FileHandle.nullDevice.fileDescriptor, STDERR_FILENO)
        }
        var cancellationStarted: TimeInterval?
        var signalExit: Int32?
        while true {
            session.tick()
            if pendingSignal != 0 {
                let value = pendingSignal
                pendingSignal = 0
                signalExit = 128 + value
                session.stop()
                child?.sendSignal(value)
                if child != nil { cancellationStarted = cancellationStarted ?? ProcessInfo.processInfo.systemUptime }
            }
            if let child, let code = child.exitCode() {
                session.stop()
                // Shells may translate a terminal signal into a normal
                // 128+signal exit rather than terminating by that signal.
                let shellCancelled = [128 + SIGHUP, 128 + SIGINT, 128 + SIGTERM].contains(code)
                if cancellationStarted != nil || child.terminatingSignal != nil || shellCancelled {
                    child.sendSignal(SIGKILL)
                }
                return signalExit ?? code
            }
            if session.isStopped {
                endpoint.shutdown()
                guard let child else { return signalExit ?? 0 }
                if let cancellationStarted {
                    if ProcessInfo.processInfo.systemUptime - cancellationStarted >= 3 { child.sendSignal(SIGKILL) }
                } else {
                    child.sendSignal(SIGTERM)
                    cancellationStarted = ProcessInfo.processInfo.systemUptime
                }
            }
            endpoint.processRequest { request in
                session.tick()
                switch request {
                case "status": break
                case "stop":
                    session.stop()
                    endpoint.shutdown()
                default: throw CLIError("Unknown session command.")
                }
                return status(id: id, session: session)
            }
            usleep(20_000)
        }
    }

    private static func status(id: String, session: Session) -> String {
        let state = session.isStopped ? "stopped" : "active"
        let lifetime = session.endDate.map { "expires=\(ISO8601DateFormatter().string(from: $0))" } ?? "indefinite"
        return "\(id): \(state) pid=\(getpid()) \(lifetime)"
    }
}
