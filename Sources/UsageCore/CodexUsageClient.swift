import Foundation

/// Reads the Codex weekly limit through `codex app-server` (JSON-RPC over stdio), the same
/// source the CLI's `/status` uses. Codex handles its own login; no credentials are read here.
public struct CodexUsageClient: UsageProvider {
    public let provider = ProviderID.codex

    private let locate: @Sendable () async throws -> URL?
    private let launch: CodexLaunch
    private let timeout: TimeInterval

    public init(locate: @escaping @Sendable () async throws -> URL? = { try await CodexLocator.shared.locateInBackground() }, timeout: TimeInterval = 30) {
        self.locate = locate
        self.launch = .external
        self.timeout = timeout
    }

    public init(bundledHelper: URL, home: URL, timeout: TimeInterval = 30) {
        self.locate = { bundledHelper }
        self.launch = .bundled(home: home)
        self.timeout = timeout
    }

    public func fetchWeekly() async throws -> LimitWindow {
        try await withSession(timeout: timeout) { session in
            let result = try await session.request(id: 2, method: "account/rateLimits/read",
                                                   params: ["excludeResetCreditDetails": true])
            return try CodexRateLimits.weeklyWindow(fromResult: result)
        }
    }

    public func signInWithDeviceCode(show: @escaping @Sendable (CodexDevicePrompt) async throws -> Void) async throws {
        try await withSession(timeout: 15 * 60) { session in
            let result = try await session.request(id: 2, method: "account/login/start",
                                                   params: ["type": "chatgptDeviceCode"])
            let prompt = try JSONDecoder().decode(CodexDevicePrompt.self, from: result)
            guard prompt.verificationUrl.scheme == "https", prompt.verificationUrl.host == "auth.openai.com",
                  prompt.verificationUrl.user == nil, prompt.verificationUrl.password == nil,
                  prompt.verificationUrl.port == nil else {
                throw UsageClientError.codexInvalidLoginURL
            }
            try await show(prompt)
            let completion = try await session.waitForNotification(method: "account/login/completed", loginID: prompt.loginId)
            guard try JSONDecoder().decode(LoginCompletion.self, from: completion).success else {
                throw UsageClientError.codexSignInFailed
            }
        }
    }

    /// Whether Codex has a signed-in account; `account` is null after sign-out.
    public func isSignedIn() async throws -> Bool {
        try await withSession(timeout: timeout) { session in
            let result = try await session.request(id: 2, method: "account/read", params: [:])
            return try JSONDecoder().decode(AccountRead.self, from: result).account != nil
        }
    }

    public func signOut() async throws {
        try await withSession(timeout: timeout) { session in
            _ = try await session.request(id: 2, method: "account/logout", params: [:])
        }
    }

    private func withSession<Result: Sendable>(
        timeout: TimeInterval,
        operation: @escaping @Sendable (AppServerSession) async throws -> Result
    ) async throws -> Result {
        let located = try await locate()
        // A cancelled request must not be reported as a missing Codex.
        try Task.checkCancellation()
        guard let executable = located else { throw UsageClientError.codexNotInstalled }
        let session = try AppServerSession(executable: executable, launch: launch)
        defer { session.close() }

        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Result.self) { group in
                group.addTask {
                    try await session.initialize()
                    return try await operation(session)
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    session.close(timedOut: true)
                    throw UsageClientError.timeout
                }
                // Cancelling is what ends the reader: it waits on a stream, not on a blocking
                // read, so it stops even when a stray child of the server keeps the pipe open.
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw UsageClientError.timeout }
                return result
            }
        } onCancel: {
            session.close()
        }
    }

    private struct LoginCompletion: Decodable {
        let success: Bool
    }

    private struct AccountRead: Decodable {
        /// Only presence matters; the account's fields are not read.
        struct Account: Decodable {}
        let account: Account?
    }
}

public struct CodexDevicePrompt: Decodable, Sendable {
    let loginId: String
    public let verificationUrl: URL
    public let userCode: String
}

enum CodexLaunch: Sendable {
    case external
    case bundled(home: URL)
}

/// A running `codex app-server` process exchanging newline-delimited JSON-RPC messages.
/// Responses are read by a single task at a time.
///
/// Output arrives through a readability handler feeding a stream. Waiting on the stream ends on
/// task cancellation and on `close()`, unlike a blocking read, which lasts until every process
/// holding the pipe (e.g. a child of a `codex` wrapper script) has exited.
final class AppServerSession: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let closeLock = NSLock()
    private var isClosed = false
    /// Set when the timeout closed the session, so the reader it wakes reports a timeout too
    /// whichever of the two errors the caller happens to receive first.
    private var timedOut = false
    private let lineContinuation: AsyncStream<String>.Continuation
    private var lines: AsyncStream<String>.Iterator

    /// - Parameter quietExitGrace: how long after a clean exit of the launched process a line
    ///   of output is waited for before the session is taken as over. Shorter in tests.
    init(executable: URL, launch: CodexLaunch = .external, quietExitGrace: TimeInterval = 10) throws {
        // A crashed server must surface as a write error, not kill the whole app with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        let (stream, continuation) = AsyncStream<String>.makeStream()
        lineContinuation = continuation
        lines = stream.makeAsyncIterator()
        process.executableURL = executable
        switch launch {
        case .external:
            process.arguments = ["app-server"]
            var environment = ProcessInfo.processInfo.environment
            let extraPath = [executable.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin"]
            environment["PATH"] = (extraPath + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
            process.environment = environment
        case .bundled(let home):
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            process.currentDirectoryURL = home
            process.arguments = []
            process.environment = ["HOME": home.path, "CODEX_HOME": home.path,
                                   "TMPDIR": FileManager.default.temporaryDirectory.path,
                                   "PATH": "/usr/bin:/bin"]
        }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // A crashed server normally ends the stream through end-of-output, with every line read.
        // Only when its stray child keeps the pipe open does that never come; then the failed
        // exit ends the stream itself. The pause is long so that the readability handler has
        // surely delivered the server's last lines (its error reply) first.
        // Decision for a clean exit: `codex` may be a launcher that starts the real server in
        // the background and exits, and that server keeps answering through the same pipe, so
        // a clean exit alone ends nothing. But if not a single line has ever arrived by
        // `quietExitGrace` after it, nobody is serving: without this a stray child holding the
        // pipe would keep a sign-in waiting for its whole 15 minutes. A launched server shows
        // itself by answering `initialize`, sent at the very start; once it has said anything
        // it may stay silent for as long as it likes (a sign-in waits for minutes).
        // Not covered: a server that answered and then exited cleanly, leaving a child on the
        // pipe. That looks the same as a launcher's server waiting, and is left to the timeout.
        let received = LineCount()
        process.terminationHandler = { process in
            if process.terminationReason == .uncaughtSignal || process.terminationStatus != 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { continuation.finish() }
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + quietExitGrace) {
                if received.value == 0 { continuation.finish() }
            }
        }
        try process.run()
        // Writes never wait (see send). Only this end of the pipe is affected, not the
        // server's reading end.
        let writeEnd = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(writeEnd, F_SETFL, fcntl(writeEnd, F_GETFL) | O_NONBLOCK)

        let buffer = LineBuffer()
        output.fileHandleForReading.readabilityHandler = { handle in
            // read(2), not `availableData`: that one raises an Objective-C exception on a read
            // error, which Swift can't catch and which would take the app down.
            var bytes = [UInt8](repeating: 0, count: 64 * 1024)
            let count = read(handle.fileDescriptor, &bytes, bytes.count)
            if count > 0 {
                for line in buffer.append(Data(bytes[0..<count])) {
                    received.add()
                    continuation.yield(line)
                }
                return
            }
            // Interrupted or nothing to read after all: the handler is called again.
            if count < 0, errno == EINTR || errno == EAGAIN { return }
            // End of output (0) or a read error. The handler must be removed or it keeps firing.
            handle.readabilityHandler = nil
            if let rest = buffer.takeRest() { continuation.yield(rest) }
            continuation.finish()
        }
    }

    func initialize() async throws {
        _ = try await request(id: 1, method: "initialize",
                              params: ["clientInfo": ["name": "aipacebar", "version": "1.0"]])
        try notify(method: "initialized")
    }

    func request(id: Int, method: String, params: [String: Any]) async throws -> Data {
        try send(["id": id, "method": method, "params": params])
        while let line = await lines.next() {
            guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  message["id"] as? Int == id else { continue }
            if let error = message["error"] as? [String: Any] {
                throw UsageClientError.codex(error["message"] as? String ?? AppLanguage.current.text("App server error", "Ошибка app-server"))
            }
            // A null or scalar result is read as an empty object: serializing it as a top-level
            // value raises an Objective-C exception that Swift can't catch.
            var result: Any = [String: Any]()
            if let value = message["result"], JSONSerialization.isValidJSONObject(value) { result = value }
            return try JSONSerialization.data(withJSONObject: result)
        }
        try Task.checkCancellation()
        throw endOfOutputError(UsageClientError.codexNoResponse)
    }

    func waitForNotification(method: String, loginID: String) async throws -> Data {
        while let line = await lines.next() {
            guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  message["method"] as? String == method,
                  let params = message["params"] as? [String: Any], params["loginId"] as? String == loginID else { continue }
            return try JSONSerialization.data(withJSONObject: params)
        }
        try Task.checkCancellation()
        throw endOfOutputError(UsageClientError.codexNoLoginResponse)
    }

    func notify(method: String) throws {
        try send(["method": method])
    }

    /// What running out of server output means: a timeout if that is why the session was closed.
    private func endOfOutputError(_ otherwise: UsageClientError) -> UsageClientError {
        closeLock.lock()
        defer { closeLock.unlock() }
        return timedOut ? .timeout : otherwise
    }

    func close(timedOut: Bool = false) {
        closeLock.lock()
        defer { closeLock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        // Before the stream is finished below, so the reader it wakes already sees the reason.
        self.timedOut = timedOut
        output.fileHandleForReading.readabilityHandler = nil
        lineContinuation.finish()
        if process.isRunning { process.terminate() }
    }

    private func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
        data.append(0x0A)
        // The write end is non-blocking, so this never waits. A blocking write to a server
        // that stopped reading could last forever: killing the server doesn't free it while
        // a child of a `codex` wrapper still holds the pipe. The requests are far smaller than
        // the pipe's buffer, so a full pipe (EAGAIN) only means nobody is reading.
        let descriptor = input.fileHandleForWriting.fileDescriptor
        var offset = 0
        while offset < data.count {
            // errno is read right next to the call that set it, before anything else can.
            let (written, code): (Int, Int32) = data.withUnsafeBytes { bytes in
                let written = write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                return (written, written < 0 ? errno : 0)
            }
            if written > 0 {
                offset += written
                continue
            }
            if written < 0, code == EINTR { continue }
            closeLock.lock()
            defer { closeLock.unlock() }
            // After the timeout closed the session, its error is the one to report.
            if timedOut { throw UsageClientError.timeout }
            if code == EAGAIN { throw UsageClientError.codexNoResponse }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}

/// Counts the lines the server has sent, to tell a pipe nobody serves from a live one.
private final class LineCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func add() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

/// Splits the server's output into lines. Used only from the pipe's readability handler,
/// which the system calls serially.
private final class LineBuffer: @unchecked Sendable {
    private var pending = Data()

    func append(_ chunk: Data) -> [String] {
        pending.append(chunk)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending.removeSubrange(pending.startIndex...newline)
        }
        return lines
    }

    /// The unterminated last line, if the output did not end with a newline.
    func takeRest() -> String? {
        defer { pending.removeAll() }
        return pending.isEmpty ? nil : String(decoding: pending, as: UTF8.self)
    }
}
