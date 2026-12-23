import Darwin
import Foundation

/// A single length-prefixed JSON object in each direction per connection.
public enum Channel {
    public struct AlreadyServing: Error {}
    public static let appBundle: Bundle = {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath()
        let root = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return root.pathExtension == "app" ? (Bundle(url: root) ?? .main) : .main
    }()
    public static let home: URL = {
        let id = appBundle.bundleIdentifier ?? "app.morescreens.desktop"
        return URL.applicationSupportDirectory.appending(path: id, directoryHint: .isDirectory)
    }()

    static func address<T>(_ operation: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = home.appending(path: "mcp.sock").path.utf8CString
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw Failure("Application Support path is too long for a Unix socket.")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.map(UInt8.init(bitPattern:))) }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(length)
        return try withUnsafePointer(to: &address) { ptr in
            try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { try operation($0, length) }
        }
    }

    private static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure("Cannot create local socket.") }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    private static func prepare(_ fd: Int32) throws {
        var uid = uid_t()
        var gid = gid_t()
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { throw Failure("Different local account.") }
        var timeout = timeval(tv_sec: 35, tv_usec: 0)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(fd, SOL_SOCKET, option, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        }
    }

    public static func connectIfRunning() throws -> Int32? {
        let fd = try makeSocket()
        do {
            guard try address({ Darwin.connect(fd, $0, $1) }) == 0 else {
                close(fd)
                return nil
            }
            try prepare(fd)
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    public static func start(_ process: @escaping (Object, @escaping (Object) -> Void) -> Void) throws {
        try FileManager.default.createDirectory(
            at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard chmod(home.path, 0o700) == 0 else { throw Failure("Cannot secure the application directory.") }
        let lock = open(home.appending(path: "service.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw Failure("Could not open the service lock.") }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(lock)
            if code == EWOULDBLOCK { throw AlreadyServing() }
            throw Failure("Could not lock the application directory.")
        }
        // Keep this descriptor open for the entire server lifetime.
        let fd = try makeSocket()
        let path = home.appending(path: "mcp.sock").path
        unlink(path)
        guard try address({ bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0
        else { throw Failure("Could not start the local MCP bridge.") }
        let limit = DispatchSemaphore(value: 16)
        DispatchQueue.global(qos: .userInitiated).async {
            while true {
                limit.wait()
                let client = accept(fd, nil, nil)
                guard client >= 0 else {
                    limit.signal()
                    if errno == EINTR { continue }
                    break
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try prepare(client)
                        let request = try read(client, limit: 128 * 1024)
                        process(request) { result in
                            DispatchQueue.global(qos: .userInitiated).async {
                                try? write(result, to: client)
                                close(client)
                                limit.signal()
                            }
                        }
                    } catch {
                        close(client)
                        limit.signal()
                    }
                }
            }
        }
    }

    public static func write(_ value: Object, to fd: Int32) throws {
        let payload = try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes])
        var length = UInt32(payload.count).bigEndian
        var data = Data(bytes: &length, count: 4)
        data.append(payload)
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let sent = Darwin.write(fd, bytes.baseAddress! + offset, bytes.count - offset)
                if sent < 0 && errno == EINTR { continue }
                guard sent > 0 else { throw Failure("The local connection closed.") }
                offset += sent
            }
        }
    }

    public static func read(_ fd: Int32, limit: Int = 20 * 1024 * 1024) throws -> Object {
        func receive(_ count: Int) throws -> Data {
            var data = Data(count: count)
            try data.withUnsafeMutableBytes { bytes in
                var offset = 0
                while offset < count {
                    let n = Darwin.read(fd, bytes.baseAddress! + offset, count - offset)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { throw Failure("No reply from MoreScreens. Check the viewer.") }
                    offset += n
                }
            }
            return data
        }
        let size = Int(try receive(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
        guard size > 0, size <= limit, let result = try JSONSerialization.jsonObject(with: receive(size)) as? Object
        else { throw Failure("Invalid local reply.") }
        return result
    }
}
