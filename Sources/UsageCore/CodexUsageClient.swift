import Foundation

/// Reads the Codex weekly limit through `codex app-server` (JSON-RPC over stdio), the same
/// source the CLI's `/status` uses. Codex handles its own login; no credentials are read here.
public struct CodexUsageClient: UsageProvider {
    public let provider = ProviderID.codex

    private let locate: @Sendable () -> URL?
    private let launch: CodexLaunch
    private let timeout: TimeInterval

    public init(locate: @escaping @Sendable () -> URL? = { CodexLocator().locate() }, timeout: TimeInterval = 30) {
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
        guard let executable = locate() else { throw UsageClientError.codexNotInstalled }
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
                    session.close()
                    throw UsageClientError.timeout
                }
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
final class AppServerSession: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let closeLock = NSLock()
    private var isClosed = false
    private var lines: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator

    init(executable: URL, launch: CodexLaunch = .external) throws {
        // A crashed server must surface as a write error, not kill the whole app with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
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
        lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
        try process.run()
    }

    func initialize() async throws {
        _ = try await request(id: 1, method: "initialize",
                              params: ["clientInfo": ["name": "aipacebar", "version": "1.0"]])
        try notify(method: "initialized")
    }

    func request(id: Int, method: String, params: [String: Any]) async throws -> Data {
        try send(["id": id, "method": method, "params": params])
        while let line = try await lines.next() {
            guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  message["id"] as? Int == id else { continue }
            if let error = message["error"] as? [String: Any] {
                throw UsageClientError.codex(error["message"] as? String ?? AppLanguage.current.text("App server error", "Ошибка app-server"))
            }
            return try JSONSerialization.data(withJSONObject: message["result"] ?? [:])
        }
        throw UsageClientError.codexNoResponse
    }

    func waitForNotification(method: String, loginID: String) async throws -> Data {
        while let line = try await lines.next() {
            guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  message["method"] as? String == method,
                  let params = message["params"] as? [String: Any], params["loginId"] as? String == loginID else { continue }
            return try JSONSerialization.data(withJSONObject: params)
        }
        throw UsageClientError.codexNoLoginResponse
    }

    func notify(method: String) throws {
        try send(["method": method])
    }

    func close() {
        closeLock.lock()
        defer { closeLock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        if process.isRunning { process.terminate() }
    }

    private func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
        data.append(0x0A)
        try input.fileHandleForWriting.write(contentsOf: data)
    }
}
