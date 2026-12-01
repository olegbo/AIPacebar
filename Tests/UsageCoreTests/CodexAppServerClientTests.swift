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
        await #expect(throws: UsageClientError.timeout) {
            try await CodexUsageClient(locate: { exe }, timeout: 1).fetchWeekly()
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

    @Test func loginShellResultIsExecutableIfFound() {
        // Depends on the machine: only checks that whatever the shell reports is usable.
        if let found = CodexLocator(candidates: [], useLoginShell: true).locate() {
            #expect(FileManager.default.isExecutableFile(atPath: found.path))
        }
    }

    @Test func returnsNilWhenNothingFound() {
        let missing = URL(fileURLWithPath: "/nonexistent/codex")
        #expect(CodexLocator(candidates: [missing], useLoginShell: false).locate() == nil)
    }
}
