import Foundation
import Darwin

private func systemError(_ operation: String) -> CLIError {
    CLIError("\(operation): \(String(cString: strerror(errno)))")
}

private func socketAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
    var address = sockaddr_un()
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
        throw CLIError("Runtime directory path is too long for a Unix socket.")
    }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    return try withUnsafePointer(to: &address) {
        try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            try body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
}

private func configure(_ fd: Int32) {
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    var yes: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
}

private func sendLine(_ fd: Int32, _ text: String) throws {
    let data = Array((text + "\n").utf8)
    try data.withUnsafeBytes { bytes in
        var offset = 0
        while offset < bytes.count {
            let sent = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
            if sent < 0, errno == EINTR { continue }
            guard sent > 0 else { throw systemError("Send session command") }
            offset += sent
        }
    }
}

private func receiveLine(_ fd: Int32) throws -> String {
    let deadline = ProcessInfo.processInfo.systemUptime + 2
    var data = Data()
    while data.count < 4096 {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { throw CLIError("Session response timed out.") }
        var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&item, 1, Int32(max(1, remaining * 1000)))
        if ready < 0, errno == EINTR { continue }
        guard ready > 0 else { throw CLIError("Session response timed out.") }
        var buffer = [UInt8](repeating: 0, count: 512)
        let count = recv(fd, &buffer, buffer.count, 0)
        if count < 0, errno == EINTR { continue }
        guard count > 0 else { throw CLIError("Session connection closed before acknowledgment.") }
        data.append(contentsOf: buffer.prefix(count))
        if let newline = data.firstIndex(of: 10) {
            guard let text = String(data: data[..<newline], encoding: .utf8) else {
                throw CLIError("Invalid session response.")
            }
            return text
        }
    }
    throw CLIError("Session message is too long.")
}

public struct RuntimeDirectory {
    let path: String

    public init() throws {
        path = ProcessInfo.processInfo.environment["ESPRESSO_RUNTIME_DIR"] ?? "/tmp/espresso-\(getuid())"
        guard path.hasPrefix("/") else { throw CLIError("ESPRESSO_RUNTIME_DIR must be an absolute path.") }
        if mkdir(path, 0o700) != 0, errno != EEXIST { throw systemError("Create runtime directory") }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw CLIError("Runtime directory must be a real directory owned by you with permissions 0700: \(path)")
        }
    }

    func socketPath(_ id: String) -> String { path + "/" + id + ".sock" }

    func sessionIDs() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: path).compactMap {
            $0.hasSuffix(".sock") ? String($0.dropLast(5)) : nil
        }.filter { $0.range(of: #"^[A-Za-z0-9_-]{1,40}$"#, options: .regularExpression) != nil }.sorted()
    }

    /// nil means no live endpoint; a timed-out or inaccessible endpoint is an error.
    public func request(_ command: String, id: String) throws -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw systemError("Create session socket") }
        defer { close(fd) }
        configure(fd)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let result = try socketAddress(socketPath(id)) { Darwin.connect(fd, $0, $1) }
        if result != 0 {
            if errno == ENOENT || errno == ECONNREFUSED { return nil }
            guard errno == EINPROGRESS else { throw systemError("Connect to session") }
            var item = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&item, 1, 2000) > 0 else { throw CLIError("Connection to session timed out.") }
            var error: Int32 = 0
            var size = socklen_t(MemoryLayout.size(ofValue: error))
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0 else { throw systemError("Connect to session") }
            if error == ENOENT || error == ECONNREFUSED { return nil }
            guard error == 0 else { throw CLIError("Connect to session: \(String(cString: strerror(error)))") }
        }
        _ = fcntl(fd, F_SETFL, 0)
        try sendLine(fd, command)
        let response = try receiveLine(fd)
        guard response.hasPrefix("OK\t") else {
            throw CLIError(response.hasPrefix("ERR\t") ? String(response.dropFirst(4)) : "Invalid session acknowledgment.")
        }
        return String(response.dropFirst(3))
    }
}

/// The persistent lock serializes ownership, including stale socket reclamation.
/// Never unlink lock files: waiters must always contend on the same inode.
final class SessionEndpoint {
    private var source: DispatchSourceRead?
    private var lockFD: Int32 = -1
    private var ownsSocket = false
    private var listener: Int32 = -1
    private let path: String

    init(directory: RuntimeDirectory, id: String) throws {
        path = directory.socketPath(id)
        lockFD = open(directory.path + "/" + id + ".lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else { throw systemError("Open session lock") }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            throw CLIError("Session '\(id)' is already running.")
        }
        var existing = stat()
        if lstat(path, &existing) == 0 {
            guard existing.st_mode & S_IFMT == S_IFSOCK, existing.st_uid == getuid() else {
                throw CLIError("Refusing to replace a non-socket endpoint: \(path)")
            }
            guard unlink(path) == 0 else { throw systemError("Remove stale session socket") }
        } else if errno != ENOENT {
            throw systemError("Inspect session socket")
        }
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw systemError("Create session listener") }
        configure(listener)
        _ = fcntl(listener, F_SETFL, O_NONBLOCK)
        guard try socketAddress(path, { Darwin.bind(listener, $0, $1) }) == 0 else {
            throw systemError("Bind session socket")
        }
        ownsSocket = true
        guard listen(listener, 16) == 0 else { throw systemError("Listen for session commands") }
    }

    /// Accept on the main thread, read/write off-thread, mutate state on main.
    /// A partial or stalled client cannot block menu tracking or power callbacks.
    func startServing(_ handle: @escaping (String) throws -> String) {
        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, self.listener >= 0 else { return }
            let client = accept(self.listener, nil, nil)
            guard client >= 0 else { return }
            configure(client)
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let command = try receiveLine(client)
                    DispatchQueue.main.async {
                        let response: String
                        do { response = "OK\t" + (try handle(command)) }
                        catch { response = "ERR\t" + String(describing: error).replacingOccurrences(of: "\n", with: " ") }
                        DispatchQueue.global(qos: .userInitiated).async {
                            defer { close(client) }
                            try? sendLine(client, response)
                        }
                    }
                } catch {
                    defer { close(client) }
                    try? sendLine(client, "ERR\t" + String(describing: error).replacingOccurrences(of: "\n", with: " "))
                }
            }
        }
        self.source = source
        source.resume()
    }

    /// Release ownership before acknowledging stop, so a new start is safe.
    /// Failed contenders never unlink the actual owner's socket.
    func shutdown() {
        source?.cancel()
        source = nil
        if listener >= 0 { close(listener); listener = -1 }
        if ownsSocket { _ = unlink(path); ownsSocket = false }
        if lockFD >= 0 { close(lockFD); lockFD = -1 }
    }

    deinit { shutdown() }
}
