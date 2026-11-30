import Foundation

/// Finds the `codex` binary. GUI apps don't inherit the shell PATH, so well-known install
/// locations are checked first and the login shell is asked as a last resort.
public struct CodexLocator: Sendable {
    public static let defaultCandidates: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.local/bin/codex",
            "\(home)/.npm-global/bin/codex",
            "\(home)/.bun/bin/codex",
        ].map(URL.init(fileURLWithPath:))
    }()

    private let candidates: [URL]
    private let useLoginShell: Bool

    public init(candidates: [URL] = CodexLocator.defaultCandidates, useLoginShell: Bool = true) {
        self.candidates = candidates
        self.useLoginShell = useLoginShell
    }

    public func locate() -> URL? {
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found
        }
        return useLoginShell ? lookUpInLoginShell() : nil
    }

    private func lookUpInLoginShell() -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v codex"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, path.hasPrefix("/"),
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }
}
