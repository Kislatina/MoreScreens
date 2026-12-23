import Darwin
import Foundation
import ScreenCore

/// Chrome reads NUL-delimited DevTools requests on fd 3 and answers on fd 4.
/// The two pipes never become listening ports or pass through a shell.
@MainActor
final class ChromePipe {
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<Object, Error>] = [:]
    private var writer: FileHandle?
    private var pid: pid_t = 0
    var onEvent: ((String, String?, Object) -> Void)?
    var onExit: (() -> Void)?

    static var executable: String? {
        let paths = ["Google Chrome.app/Contents/MacOS/Google Chrome", "Chromium.app/Contents/MacOS/Chromium"]
        return ["/Applications", NSHomeDirectory() + "/Applications"]
            .flatMap { base in paths.map { base + "/" + $0 } }
            .first(where: FileManager.default.isExecutableFile)
    }

    init(profile: URL) throws {
        guard let executable = Self.executable else {
            throw Failure("Install Google Chrome or Chromium in Applications to open a page.")
        }
        try FileManager.default.createDirectory(
            at: profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let input = Pipe()
        let output = Pipe()
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawnattr_setflags(&attributes, Int16(bitPattern: UInt16(POSIX_SPAWN_CLOEXEC_DEFAULT)))
        for fd in 0...2 as ClosedRange<Int32> {
            posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", O_RDWR, 0)
        }

        // Duplicate above 4 so neither destination can clobber the other source.
        let readFD = fcntl(input.fileHandleForReading.fileDescriptor, F_DUPFD_CLOEXEC, 5)
        let writeFD = fcntl(output.fileHandleForWriting.fileDescriptor, F_DUPFD_CLOEXEC, 5)
        defer {
            close(readFD)
            close(writeFD)
        }
        guard readFD >= 0, writeFD >= 0,
            posix_spawn_file_actions_adddup2(&actions, readFD, 3) == 0,
            posix_spawn_file_actions_adddup2(&actions, writeFD, 4) == 0
        else {
            throw Failure("Could not create browser pipes.")
        }
        let args = [
            executable, "--headless", "--remote-debugging-pipe", "--user-data-dir=\(profile.path)",
            "--window-size=1440,858", "--no-first-run", "--no-default-browser-check", "--mute-audio",
            "--disable-extensions", "--disable-sync", "--disable-notifications", "--disable-background-networking",
            "--disable-component-update", "--disable-session-crashed-bubble", "--disable-features=Translate",
            "--no-startup-window",
        ]
        let argv = args.map { strdup($0) } + [nil]
        let env =
            ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "PATH"].compactMap { key in
                ProcessInfo.processInfo.environment[key].map { key + "=" + $0 }
            }.map { strdup($0) } + [nil]
        defer { for argument in argv + env { free(argument) } }
        let status = argv.withUnsafeBufferPointer {
            posix_spawn(&pid, executable, &actions, &attributes, $0.baseAddress!, env)
        }
        guard status == 0 else { throw Failure("Cannot start the browser (\(status)).") }
        input.fileHandleForReading.closeFile()
        output.fileHandleForWriting.closeFile()
        writer = input.fileHandleForWriting

        let child = pid
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let data = reader.availableData
                if data.isEmpty { break }
                // Search only the new bytes. A high-resolution frame may span hundreds of reads.
                buffer.append(data)
                var cursor = buffer.endIndex - data.count
                while let end = buffer[cursor...].firstIndex(of: 0) {
                    let chunk = buffer[..<end]
                    if let message = try? JSONSerialization.jsonObject(with: chunk) as? Object {
                        DispatchQueue.main.async { [weak self] in self?.receive(message) }
                    }
                    buffer.removeSubrange(...end)
                    cursor = buffer.startIndex
                }
                if buffer.count > 32 * 1024 * 1024 { break }
            }
            DispatchQueue.main.async { [weak self] in self?.disconnected() }
            while waitpid(child, nil, 0) == -1 && errno == EINTR {}
        }
    }

    func closeBrowser() {
        try? writer?.write(contentsOf: Data("{\"id\":0,\"method\":\"Browser.close\"}\0".utf8))
        disconnected()
    }

    private func disconnected() {
        guard writer != nil else { return }
        try? writer?.close()
        writer = nil
        let outstanding = pending
        pending.removeAll()
        for call in outstanding.values { call.resume(throwing: Failure("The browser disconnected.")) }
        onExit?()
    }

    @discardableResult
    func call(_ method: String, _ params: Object = [:], session: String? = nil) async throws -> Object {
        guard let writer else { throw Failure("The browser is closed.") }
        nextID += 1
        let id = nextID
        var message: Object = ["id": id, "method": method, "params": params]
        message["sessionId"] = session
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do { try writer.write(contentsOf: data) } catch {
                pending.removeValue(forKey: id)?.resume(throwing: error)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                self?.pending.removeValue(forKey: id)?.resume(
                    throwing: Failure("Browser timed out during \(method)."))
            }
        }
    }

    private func receive(_ message: Object) {
        guard let id = message["id"] as? Int else {
            if let method = message["method"] as? String {
                onEvent?(method, message["sessionId"] as? String, message["params"] as? Object ?? [:])
            }
            return
        }
        guard let continuation = pending.removeValue(forKey: id) else { return }
        if let error = message["error"] as? Object {
            continuation.resume(throwing: Failure(error["message"] as? String ?? "Browser error."))
        } else {
            continuation.resume(returning: message["result"] as? Object ?? [:])
        }
    }
}
