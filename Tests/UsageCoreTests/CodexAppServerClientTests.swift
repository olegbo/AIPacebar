import Foundation
import Testing
@testable import UsageCore

/// Runs the real client against a fake `codex` shell script that speaks the app-server protocol.
@Suite struct CodexAppServerClientTests {
    static let rateLimits = #"{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":10080,"resetsAt":1796611256}}}"#

    func fakeCodex(respondingTo2 reply: String?) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fake-codex-\(UUID().uuidString)")
        let second = reply.map { "echo '\($0)'" } ?? "sleep 30"
        let script = """
        #!/bin/sh
        [ "$1" = "app-server" ] || exit 64
        while IFS= read -r line; do
          case "$line" in
            *'"initialize"'*) echo '{"method":"remoteControl/status/changed","params":{}}'; echo '{"id":1,"result":{}}' ;;
            *'"account/rateLimits/read"'*) \(second) ;;
          esac
        done
        """
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func readsWeeklyWindow() async throws {
        let exe = try fakeCodex(respondingTo2: #"{"id":2,"result":\#(Self.rateLimits)}"#)
        defer { try? FileManager.default.removeItem(at: exe) }
        let window = try await CodexUsageClient(locate: { exe }, timeout: 10).fetchWeekly()
        #expect(window.utilization == 12)
    }

    @Test func rpcErrorIsReported() async throws {
        let exe = try fakeCodex(respondingTo2: #"{"id":2,"error":{"code":-32600,"message":"not logged in"}}"#)
        defer { try? FileManager.default.removeItem(at: exe) }
        await #expect(throws: UsageClientError.codex("not logged in")) {
            try await CodexUsageClient(locate: { exe }, timeout: 10).fetchWeekly()
        }
    }

    @Test func hangingServerTimesOut() async throws {
        let exe = try fakeCodex(respondingTo2: nil)
        defer { try? FileManager.default.removeItem(at: exe) }
        let started = Date()
        await #expect(throws: UsageClientError.timeout) {
            try await CodexUsageClient(locate: { exe }, timeout: 1).fetchWeekly()
        }
        // The script's `sleep 30` outlives the script and keeps the output pipe open;
        // the timeout must not wait for it.
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func nullResultIsAnErrorNotACrash() async throws {
        let exe = try fakeCodex(respondingTo2: #"{"id":2,"result":null}"#)
        defer { try? FileManager.default.removeItem(at: exe) }
        await #expect(throws: UsageClientError.noWeeklyLimit) {
            try await CodexUsageClient(locate: { exe }, timeout: 10).fetchWeekly()
        }
    }

    @Test func crashedServerFailsWithoutKillingTheApp() async throws {
        let exe = FileManager.default.temporaryDirectory.appendingPathComponent("dead-codex-\(UUID().uuidString)")
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        defer { try? FileManager.default.removeItem(at: exe) }
        await #expect(throws: (any Error).self) {
            try await CodexUsageClient(locate: { exe }, timeout: 5).fetchWeekly()
        }
    }

    @Test func missingBinary() async {
        await #expect(throws: UsageClientError.codexNotInstalled) {
            try await CodexUsageClient(locate: { nil }).fetchWeekly()
        }
    }

    @Test func providerIdentity() {
        #expect(CodexUsageClient(locate: { nil }).provider == .codex)
        #expect(ClaudeUsageClient().provider == .claude)
        #expect(ProviderID.allCases.map(\.displayName) == ["Claude", "Codex"])
        #expect(ProviderID.allCases.map(\.badge) == ["CL", "CX"])
    }

    private func withEmbeddedHelper(
        loginHost: String = "auth.openai.com",
        account: String = #"{"type":"chatgpt","email":"user@example.com","planType":"plus"}"#,
        _ run: (CodexUsageClient) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("embedded-codex-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("codex-app-server")
        let script = """
        #!/bin/sh
        [ "$#" -eq 0 ] && [ "$HOME" = "$CODEX_HOME" ] && [ "$PWD" -ef "$CODEX_HOME" ] || exit 64
        while IFS= read -r line; do
          case "$line" in
            *'"initialize"'*) echo '{"id":1,"result":{}}' ;;
            *'"account/rateLimits/read"'*) echo '{"id":2,"result":\(Self.rateLimits)}' ;;
            *'"account/login/start"'*)
              case "$line" in *'"chatgptDeviceCode"'*) ;; *) exit 65 ;; esac
              echo '{"id":2,"result":{"type":"chatgptDeviceCode","loginId":"test","verificationUrl":"https://\(loginHost)/codex/device","userCode":"TEST-CODE"}}'
              echo '{"method":"account/login/completed","params":{"loginId":"other","success":false}}'
              echo '{"method":"account/login/completed","params":{"loginId":"test","success":true}}'
              ;;
            *'"account/logout"'*) echo '{"id":2,"result":{}}' ;;
            *'"account/read"'*) echo '{"id":2,"result":{"account":\(account),"requiresOpenaiAuth":true}}' ;;
          esac
        done
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try await run(CodexUsageClient(bundledHelper: executable, home: directory.appendingPathComponent("home"), timeout: 10))
    }

    @Test func embeddedHelperGetsIsolatedHomeAndSupportsSignIn() async throws {
        try await withEmbeddedHelper { client in
            try await client.signInWithDeviceCode { prompt in
                #expect(prompt.userCode == "TEST-CODE")
                #expect(prompt.verificationUrl.host == "auth.openai.com")
            }
            let weekly = try await client.fetchWeekly()
            #expect(weekly.utilization == 12)
            try await client.signOut()
        }
    }

    @Test func reportsSignedInWhenCodexHasAnAccount() async throws {
        try await withEmbeddedHelper { client in
            let signedIn = try await client.isSignedIn()
            #expect(signedIn)
        }
    }

    @Test func reportsSignedOutWhenAccountIsNull() async throws {
        try await withEmbeddedHelper(account: "null") { client in
            let signedIn = try await client.isSignedIn()
            #expect(!signedIn)
        }
    }

    @Test func refusesLoginURLFromUnexpectedHost() async throws {
        try await withEmbeddedHelper(loginHost: "example.com") { client in
            await #expect(throws: UsageClientError.codexInvalidLoginURL) {
                try await client.signInWithDeviceCode { _ in
                    Issue.record("Unapproved login URL reached the UI")
                }
            }
        }
    }
}

@Suite struct CodexLocatorTests {
    @Test func findsFirstExecutableCandidate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("codex")
        try Data("#!/bin/sh\n".utf8).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)

        let found = CodexLocator(candidates: [dir.appendingPathComponent("missing"), exe], useLoginShell: false).locate()
        #expect(found == exe)
    }

    /// A stand-in for the login shell, so the tests don't depend on the machine's own profile.
    /// `runs` gets one line per launch.
    private func withFakeShell(_ body: String, _ run: (_ shell: URL, _ codex: URL, _ runs: URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shell-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (shell, codex, runs) = try makeFakeShell(body, in: dir)
        try run(shell, codex, runs)
    }

    /// The same for tests that wait on async code.
    private func withFakeShellAsync(_ body: String, _ run: (_ shell: URL, _ codex: URL, _ runs: URL) async throws -> Void) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shell-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (shell, codex, runs) = try makeFakeShell(body, in: dir)
        try await run(shell, codex, runs)
    }

    private func makeFakeShell(_ body: String, in dir: URL) throws -> (shell: URL, codex: URL, runs: URL) {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let codex = dir.appendingPathComponent("codex")
        let runs = dir.appendingPathComponent("runs")
        let shell = dir.appendingPathComponent("shell")
        try Data("#!/bin/sh\n".utf8).write(to: codex)
        let script = "#!/bin/sh\necho run >> '\(runs.path)'\n" + body.replacingOccurrences(of: "$CODEX", with: codex.path) + "\n"
        try Data(script.utf8).write(to: shell)
        for file in [codex, shell] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return (shell, codex, runs)
    }

    private func launches(_ runs: URL) -> Int {
        (try? String(contentsOf: runs, encoding: .utf8))?.split(separator: "\n").count ?? 0
    }

    @Test func loginShellAnswerIsPickedOutOfProfileOutput() throws {
        // A banner before the answer and a path-like line after it, as ~/.zlogout may print.
        try withFakeShell("echo 'Welcome back'\necho '\(CodexLocator.answerMarker)$CODEX'\necho /tmp") { shell, codex, _ in
            #expect(CodexLocator(candidates: [], shell: shell).locate()?.path == codex.path)
        }
    }

    /// The real zsh with the real command, so a slip in its quoting can't hide behind the fake
    /// shell. An empty ZDOTDIR keeps the machine's own profile out of it.
    @Test func realZshFindsCodexOnPath() throws {
        try withFakeShell("") { _, codex, _ in
            let emptyProfile = codex.deletingLastPathComponent().appendingPathComponent("zdotdir")
            try FileManager.default.createDirectory(at: emptyProfile, withIntermediateDirectories: true)
            let environment = ["ZDOTDIR": emptyProfile.path, "HOME": emptyProfile.path,
                               "PATH": "\(codex.deletingLastPathComponent().path):/usr/bin:/bin"]
            let locator = CodexLocator(candidates: [], shellTimeout: 30, shellEnvironment: environment)
            // Only the name is checked: zsh puts the system folders first on PATH, and a machine
            // may have its own codex there.
            #expect(locator.locate()?.lastPathComponent == "codex")
        }
    }

    @Test func interactiveShellWithoutAnswerIsNotANo() throws {
        // Plain run: "no codex". Interactive run: no marker at all, as after `exec fish`.
        // ~/.zshrc never got to say where codex is, so the plain "no" isn't the last word.
        try withFakeShell("case \"$1\" in -ilc) exit 0 ;; esac\necho '\(CodexLocator.answerMarker)'") { shell, _, _ in
            #expect(CodexLocator(candidates: [], shell: shell).lookUp() == .unknown)
        }
    }

    @Test func timedOutShellTakesItsChildrenWithIt() throws {
        // The "profile" starts a program that outlives it; `kill -0` on its pid tells whether
        // it is still there after the shell was given up.
        let pidFile = FileManager.default.temporaryDirectory.appendingPathComponent("child-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        try withFakeShell("sleep 60 &\necho $! > '\(pidFile.path)'\nsleep 30") { shell, _, _ in
            #expect(CodexLocator(candidates: [], shell: shell, shellTimeout: 1).lookUp() == .unknown)
            let text = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            let child = try #require(pid_t(text))
            Thread.sleep(forTimeInterval: 0.5)
            #expect(kill(child, 0) == -1)
        }
    }

    @Test func loginShellMissIsCached() throws {
        try withFakeShell("echo '\(CodexLocator.answerMarker)'") { shell, _, runs in
            let locator = CodexLocator(candidates: [], shell: shell)
            #expect(locator.lookUp() == .notFound)
            #expect(locator.lookUp() == .notFound)
            // One lookup starts the shell twice (plain, then interactive); the second is cached.
            #expect(launches(runs) == 2)
        }
    }

    @Test func hangingLoginShellIsGivenUp() throws {
        try withFakeShell("sleep 30") { shell, _, _ in
            let started = Date()
            // Not "not found": a shell that gives no answer says nothing about Codex.
            #expect(CodexLocator(candidates: [], shell: shell, shellTimeout: 1).lookUp() == .unknown)
            #expect(Date().timeIntervalSince(started) < 10)
        }
    }

    @Test func answerOfAShellThatHangsOnExitIsUsed() throws {
        // As with a ~/.zlogout that never returns: the answer is printed, then the shell hangs.
        try withFakeShell("echo '\(CodexLocator.answerMarker)$CODEX'\nsleep 30") { shell, codex, _ in
            let started = Date()
            #expect(CodexLocator(candidates: [], shell: shell, shellTimeout: 1).locate()?.path == codex.path)
            #expect(Date().timeIntervalSince(started) < 10)
        }
    }

    @Test func cachedNoAnswerIsNotANewShellLookup() throws {
        try withFakeShell("sleep 30") { shell, _, _ in
            let locator = CodexLocator(candidates: [], shell: shell, shellTimeout: 1)
            #expect(locator.shellLookupsFinished == 0)
            #expect(locator.lookUp() == .unknown)
            #expect(locator.lookUp() == .unknown)
            // The second answer came from the cache, during the pause after the failure.
            #expect(locator.shellLookupsFinished == 1)
        }
    }

    @Test func askingAgainKeepsAFoundPathAndDropsAMiss() throws {
        try withFakeShell("echo '\(CodexLocator.answerMarker)$CODEX'") { shell, codex, runs in
            let locator = CodexLocator(candidates: [], shell: shell)
            #expect(locator.locate()?.path == codex.path)
            locator.askShellAgain()
            #expect(locator.locate()?.path == codex.path)
            #expect(launches(runs) == 1)
        }
        try withFakeShell("echo '\(CodexLocator.answerMarker)'") { shell, _, runs in
            let locator = CodexLocator(candidates: [], shell: shell)
            #expect(locator.lookUp() == .notFound)
            locator.askShellAgain()
            #expect(locator.lookUp() == .notFound)
            #expect(launches(runs) == 4)
        }
    }

    /// A UserDefaults key of its own for one test, removed afterwards.
    private func withRememberedPathKey(_ run: (String) throws -> Void) rethrows {
        let key = "test.codex.shellFoundPath.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        try run(key)
    }

    @Test func rememberedBinaryOutlivesAShellThatNoLongerHasItOnPath() throws {
        try withFakeShell("echo '\(CodexLocator.answerMarker)'") { shell, codex, _ in
            try withRememberedPathKey { key in
                UserDefaults.standard.set(codex.path, forKey: key)
                let locator = CodexLocator(candidates: [], shell: shell, rememberedPathKey: key)
                #expect(locator.locate()?.path == codex.path)
                #expect(UserDefaults.standard.string(forKey: key) == codex.path)
            }
        }
    }

    @Test func rememberedPathIsForgottenOnceTheBinaryIsGone() throws {
        try withFakeShell("echo '\(CodexLocator.answerMarker)'") { shell, codex, _ in
            try withRememberedPathKey { key in
                UserDefaults.standard.set(codex.path, forKey: key)
                try FileManager.default.removeItem(at: codex)
                let locator = CodexLocator(candidates: [], shell: shell, rememberedPathKey: key)
                #expect(locator.lookUp() == .notFound)
                #expect(UserDefaults.standard.string(forKey: key) == nil)
            }
        }
    }

    @Test func shellAnswerReplacesTheRememberedPath() throws {
        try withFakeShell("echo '\(CodexLocator.answerMarker)$CODEX'") { shell, codex, _ in
            try withRememberedPathKey { key in
                // Another executable that is still there, as an old node version would be.
                UserDefaults.standard.set(shell.path, forKey: key)
                let locator = CodexLocator(candidates: [], shell: shell, rememberedPathKey: key)
                #expect(locator.locate()?.path == codex.path)
                #expect(UserDefaults.standard.string(forKey: key) == codex.path)
            }
        }
    }

    @Test func rememberedPathStandsInForAShellThatHangs() throws {
        try withFakeShell("sleep 30") { shell, codex, _ in
            try withRememberedPathKey { key in
                UserDefaults.standard.set(codex.path, forKey: key)
                let locator = CodexLocator(candidates: [], shell: shell, shellTimeout: 1, rememberedPathKey: key)
                #expect(locator.locateWithoutShell()?.path == codex.path)
                #expect(locator.locate()?.path == codex.path)
            }
        }
    }

    /// Starts a lookup, calls `askShellAgain()` half a second into it and waits for the end.
    private func lookUpAskingAgainMidway(_ locator: CodexLocator) -> CodexLocator.Answer? {
        let done = DispatchSemaphore(value: 0)
        let result = ResultBox()
        DispatchQueue.global().async {
            result.set(locator.lookUp())
            done.signal()
        }
        Thread.sleep(forTimeInterval: 0.5)
        locator.askShellAgain()
        return done.wait(timeout: .now() + 30) == .success ? result.get() : nil
    }

    @Test func askingAgainDuringALookupRepeatsANotFound() throws {
        // Each shell run takes a second, so the request lands mid-lookup. "Not found" may
        // predate an install the user has just finished: asked once more, and only once.
        try withFakeShell("sleep 1\necho '\(CodexLocator.answerMarker)'") { shell, _, runs in
            let locator = CodexLocator(candidates: [], shell: shell)
            #expect(lookUpAskingAgainMidway(locator) == .notFound)
            #expect(locator.shellLookupsFinished == 2)
            #expect(locator.lookUp() == .notFound)
            #expect(launches(runs) == 4)
        }
    }

    @Test func askingAgainDuringALookupDoesNotRepeatAHangingShell() throws {
        try withFakeShell("sleep 30") { shell, _, runs in
            let locator = CodexLocator(candidates: [], shell: shell, shellTimeout: 1)
            #expect(lookUpAskingAgainMidway(locator) == .unknown)
            // The request made during the lookup is spent: the next call answers from the cache.
            #expect(locator.lookUp() == .unknown)
            #expect(launches(runs) == 1)
            #expect(locator.shellLookupsFinished == 1)
        }
    }

    @Test func backgroundLookupsAtTheSameTimeShareOneShellRun() async throws {
        try await withFakeShellAsync("sleep 1\necho '\(CodexLocator.answerMarker)$CODEX'") { shell, codex, runs in
            let locator = CodexLocator(candidates: [], shell: shell)
            let paths = try await withThrowingTaskGroup(of: String?.self) { group in
                for _ in 0..<5 {
                    group.addTask { try await locator.locateInBackground()?.path }
                }
                var paths: [String?] = []
                for try await path in group { paths.append(path) }
                return paths
            }
            // Everyone who asked gets the answer, from a single shell launch.
            #expect(paths == Array(repeating: codex.path as String?, count: 5))
            #expect(launches(runs) == 1)
            #expect(locator.shellLookupsFinished == 1)
        }
    }

    @Test func cancelledBackgroundLookupReturnsAtOnceAndLeavesTheOthersWaiting() async throws {
        try await withFakeShellAsync("sleep 3\necho '\(CodexLocator.answerMarker)$CODEX'") { shell, codex, runs in
            let locator = CodexLocator(candidates: [], shell: shell)
            let patient = Task { try await locator.locateInBackground()?.path }
            let impatient = Task { try await locator.locateInBackground()?.path }
            try await Task.sleep(nanoseconds: 500_000_000)
            let cancelledAt = Date()
            impatient.cancel()
            await #expect(throws: CancellationError.self) { try await impatient.value }
            // Not held until the shell is done.
            #expect(Date().timeIntervalSince(cancelledAt) < 1.5)
            #expect(try await patient.value == codex.path)
            #expect(launches(runs) == 1)
        }
    }

    private func fakeCodex(script: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fake-codex-\(UUID().uuidString)")
        try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func cleanExitWithAStrayChildOnThePipeEndsTheSession() async throws {
        // The server exits 0 without a word; its child keeps the output pipe open.
        let exe = try fakeCodex(script: "sleep 30 &\nexit 0")
        defer { try? FileManager.default.removeItem(at: exe) }
        let session = try AppServerSession(executable: exe, quietExitGrace: 1)
        defer { session.close() }
        let started = Date()
        await #expect(throws: UsageClientError.codexNoResponse) {
            _ = try await session.request(id: 1, method: "initialize", params: [:])
        }
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func serverLeftBehindByALauncherKeepsAnsweringAfterTheGracePeriod() async throws {
        // The launcher exits 0 at once; the server it started answers the first request soon
        // and the second only after the grace period has long passed.
        let server = "read -r line; echo '{\"id\":1,\"result\":{}}'; read -r line; sleep 3; echo '{\"id\":2,\"result\":{}}'"
        // `<&0`: a background job in sh would otherwise get /dev/null for its input.
        let exe = try fakeCodex(script: "( \(server) ) <&0 &\nexit 0")
        defer { try? FileManager.default.removeItem(at: exe) }
        let session = try AppServerSession(executable: exe, quietExitGrace: 1)
        defer { session.close() }
        _ = try await session.request(id: 1, method: "initialize", params: [:])
        _ = try await session.request(id: 2, method: "later", params: [:])
    }

    @Test func writeToAServerThatStoppedReadingFailsInsteadOfHanging() async throws {
        let exe = FileManager.default.temporaryDirectory.appendingPathComponent("deaf-codex-\(UUID().uuidString)")
        try Data("#!/bin/sh\nsleep 30\n".utf8).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        defer { try? FileManager.default.removeItem(at: exe) }
        let session = try AppServerSession(executable: exe)
        defer { session.close() }
        // Far more than a pipe holds, to a server that never reads: a blocking write would
        // wait here for the whole `sleep 30` and beyond.
        let started = Date()
        await #expect(throws: UsageClientError.codexNoResponse) {
            _ = try await session.request(id: 1, method: "test", params: ["blob": String(repeating: "a", count: 1_000_000)])
        }
        #expect(Date().timeIntervalSince(started) < 5)
    }

    @Test func returnsNilWhenNothingFound() {
        let missing = URL(fileURLWithPath: "/nonexistent/codex")
        #expect(CodexLocator(candidates: [missing], useLoginShell: false).locate() == nil)
    }
}

/// Carries a lookup answer out of a Dispatch block.
private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var answer: CodexLocator.Answer?

    func set(_ answer: CodexLocator.Answer) {
        lock.lock()
        self.answer = answer
        lock.unlock()
    }

    func get() -> CodexLocator.Answer? {
        lock.lock()
        defer { lock.unlock() }
        return answer
    }
}
