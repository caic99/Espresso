import Foundation
import Darwin

/// One server in the menu bar app owns the state used by every interface.
public final class AppSessionServer {
    static let endpointID = "_app-control-v2"
    static let greeting = "Espresso app control v2"
    private let endpoint: SessionEndpoint
    private let sessions = SharedSessions()
    private let application: SessionApplication
    private var timer: Timer?
    private var stopped = false
    public var statusDetail: () -> String = { "" }

    public init(apply: @escaping (SessionSnapshot) throws -> Void) throws {
        endpoint = try SessionEndpoint(directory: RuntimeDirectory(), id: Self.endpointID)
        application = SessionApplication(apply: apply)
    }

    public var snapshot: SessionSnapshot { sessions.snapshot }

    public func startServing() {
        endpoint.startServing { [weak self] request in
            guard let self, !self.stopped else { throw CLIError("Espresso is quitting.") }
            return try self.handle(request)
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.sessions.tick()
            try? self.applyChanges()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    public func startFromMenu(minutes: Int?) throws {
        sessions.start(id: "default", minutes: minutes, blockLid: nil)
        try applyChanges()
    }

    public func stopAll() throws {
        sessions.stop(id: nil)
        try applyChanges(force: true)
    }

    public func useLidPreference() throws {
        sessions.useLidPreference()
        try applyChanges()
    }

    public func shutdown() {
        stopped = true
        timer?.invalidate()
        sessions.stop(id: nil)
        try? applyChanges(force: true)
        endpoint.shutdown()
    }

    private func applyChanges(force: Bool = false) throws {
        try application.reconcile(sessions, force: force)
    }

    private func handle(_ request: String) throws -> String {
        sessions.tick()
        try applyChanges()
        let parts = request.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard let verb = parts.first else { throw CLIError("Empty request.") }
        if verb == "hello", parts.count == 1 { return Self.greeting }
        if verb == "begin", parts.count == 4 {
            try validateID(parts[1])
            guard UUID(uuidString: parts[2]) != nil, let pid = Int32(parts[3]), pid > 0,
                  let owner = ProcessIdentity.capture(pid) else { throw CLIError("Invalid run owner.") }
            try sessions.begin(id: parts[1], token: parts[2], owner: owner)
            try applyChanges()
            return renderStatus(id: parts[1])
        }
        if ["check", "finish"].contains(verb), parts.count == 3 {
            try validateID(parts[1])
            guard UUID(uuidString: parts[2]) != nil else { throw CLIError("Invalid run token.") }
            if verb == "finish" {
                sessions.finish(id: parts[1], token: parts[2])
                try applyChanges()
            }
            return sessions.contains(id: parts[1], token: parts[2]) ? "active" : "stopped"
        }
        // Reuse public argument validation rather than trusting raw IPC fields.
        let command = try CLICommand.parse(parts)
        switch command {
        case .start(let id, let minutes, let blockLid):
            sessions.start(id: id, minutes: minutes, blockLid: blockLid)
            try applyChanges()
            return renderStatus(id: id)
        case .stop(let id):
            sessions.stop(id: id)
            try applyChanges(force: true)
            return id.map { "\($0): stopped" } ?? "All sessions stopped."
        case .status(let id): return renderStatus(id: id)
        default: throw CLIError("Unsupported app request.")
        }
    }

    private func validateID(_ id: String) throws {
        _ = try CLICommand.parse(["status", "--id", id])
    }

    private func renderStatus(id: String?) -> String {
        let cleanup = application.pendingError == nil ? "" : " cleanup=failed"
        let detail = statusDetail() + cleanup
        return sessions.status(id: id, pid: getpid()) + (detail.isEmpty ? "" : " " + detail)
    }

    deinit { timer?.invalidate() }
}
