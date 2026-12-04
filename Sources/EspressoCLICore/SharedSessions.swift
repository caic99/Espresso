import Foundation
import Darwin

struct ProcessIdentity: Equatable {
    let pid: Int32
    let seconds: UInt64
    let microseconds: UInt64

    static func capture(_ pid: Int32) -> ProcessIdentity? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_status != 5 else { return nil } // Darwin SZOMB
        return ProcessIdentity(pid: pid, seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
    }

    var isAlive: Bool { Self.capture(pid) == self }
}

public struct SessionSnapshot: Equatable {
    public let count: Int
    public let endDate: Date?
    public let blockLid: Bool?
    public var isActive: Bool { count > 0 }

    public func shouldBlockLid(preference: Bool, allowed: Bool = true) -> Bool {
        isActive && allowed && (blockLid ?? preference)
    }
}

/// Main-thread state for both menu actions and acknowledged CLI requests.
final class SharedSessions {
    private struct Entry {
        let endDate: Date?
        var blockLid: Bool?
        let token: String?
        let owner: ProcessIdentity?
    }
    private var entries: [String: Entry] = [:]
    private let isOwnerAlive: (ProcessIdentity) -> Bool
    private(set) var revision: UInt64 = 0

    init(isOwnerAlive: @escaping (ProcessIdentity) -> Bool = { $0.isAlive }) {
        self.isOwnerAlive = isOwnerAlive
    }

    var snapshot: SessionSnapshot {
        let values = Array(entries.values)
        let end = values.contains(where: { $0.endDate == nil }) ? nil : values.compactMap(\.endDate).max()
        let lid: Bool? = values.contains(where: { $0.blockLid == true }) ? true
            : (values.contains(where: { $0.blockLid == nil }) ? nil : false)
        return SessionSnapshot(count: values.count, endDate: end, blockLid: lid)
    }

    func start(id: String, minutes: Int?, blockLid: Bool?, now: Date = Date()) {
        entries[id] = Entry(endDate: minutes.map { now.addingTimeInterval(Double($0) * 60) },
                            blockLid: blockLid, token: nil, owner: nil)
        revision &+= 1
    }

    func begin(id: String, token: String, owner: ProcessIdentity, now: Date = Date()) throws {
        tick(now: now)
        guard entries[id] == nil else { throw CLIError("Session '\(id)' is already running.") }
        entries[id] = Entry(endDate: nil, blockLid: nil, token: token, owner: owner)
        revision &+= 1
    }

    func contains(id: String, token: String) -> Bool { entries[id]?.token == token }

    func finish(id: String, token: String) {
        if contains(id: id, token: token) { stop(id: id) }
    }

    func stop(id: String?) {
        if let id {
            if entries.removeValue(forKey: id) != nil { revision &+= 1 }
        } else if !entries.isEmpty {
            entries.removeAll()
            revision &+= 1
        }
    }

    func useLidPreference() {
        for id in Array(entries.keys) { entries[id]?.blockLid = nil }
        revision &+= 1
    }

    func tick(now: Date = Date()) {
        let expired = entries.filter {
            ($0.value.endDate.map { $0 <= now } ?? false)
                || ($0.value.owner.map { !isOwnerAlive($0) } ?? false)
        }.map(\.key)
        for id in expired { stop(id: id) }
    }

    func status(id: String?, pid: Int32) -> String {
        let ids = id.map { [$0] } ?? entries.keys.sorted()
        let lines = ids.map { name -> String in
            guard let entry = entries[name] else { return "\(name): stopped pid=\(pid)" }
            let duration = entry.endDate.map { "expires=\(ISO8601DateFormatter().string(from: $0))" } ?? "indefinite"
            return "\(name): active pid=\(pid) \(duration)"
        }
        return lines.isEmpty ? "No active sessions. pid=\(pid)" : lines.joined(separator: " | ")
    }
}
