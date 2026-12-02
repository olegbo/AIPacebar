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

    /// The app's locator. Shared so the shell lookup, which starts a whole shell, is cached
    /// across refreshes instead of repeated on each one. It also remembers across launches
    /// where the shell found Codex.
    ///
    /// Decisions:
    /// - The found path is remembered, not the bar layout derived from it. A saved layout counts
    ///   as the user's choice and would stop the default layout from adding Claude later, once
    ///   its export is set up.
    /// - The remembered path decides the layout at launch and stands in whenever the shell
    ///   has no path to offer (no answer, or "not on PATH"), as long as the file is still
    ///   executable: a pill shown because of that file must not then say "not installed".
    ///   A path the shell does report wins and replaces it, so a Codex moved to another place
    ///   (a new node version) is picked up at the next launch.
    /// - Within a session a found path is kept while it stays executable, Refresh included
    ///   (see askShellAgain). A second Codex installed elsewhere while the old one still works
    ///   is therefore used only after a relaunch; asking the shell on every Refresh instead
    ///   would run the user's profile each time for an answer that almost never changes.
    public static let shared = CodexLocator(rememberedPathKey: "codex.shellFoundPath")

    /// How long "the shell found nothing" is trusted. Decision: long, not short. Every lookup
    /// runs the user's shell profile twice (side effects included), and with the Codex pill on
    /// but Codex not installed a short interval would do that on each 5-minute refresh. The
    /// price: a Codex installed outside the well-known paths while the app runs is noticed up
    /// to this much later, or at once after Refresh in the menu or a relaunch.
    private static let missRetryInterval: TimeInterval = 30 * 60

    /// Prefix of the one output line that carries the shell's answer.
    static let answerMarker = "__aipacebar_codex__="

    enum Answer: Equatable, Sendable {
        case found(URL)
        /// Codex is not in the known places and the shell has none on its PATH.
        case notFound
        /// The shell timed out or could not answer: says nothing about whether Codex is installed.
        case unknown
    }

    private let candidates: [URL]
    private let useLoginShell: Bool
    private let shell: URL
    private let shellTimeout: TimeInterval
    private let rememberedPathKey: String?
    private let shellEnvironment: [String: String]?
    private let cache = ShellLookupCache()
    private let background = SharedLookup()

    /// `shell`, `shellTimeout` and `shellEnvironment` exist for tests; the app uses the defaults.
    /// `rememberedPathKey` is the UserDefaults key under which a shell-found path is kept.
    public init(candidates: [URL] = CodexLocator.defaultCandidates, useLoginShell: Bool = true,
                shell: URL = URL(fileURLWithPath: "/bin/zsh"), shellTimeout: TimeInterval = 15,
                rememberedPathKey: String? = nil, shellEnvironment: [String: String]? = nil) {
        self.shellEnvironment = shellEnvironment
        self.candidates = candidates
        self.useLoginShell = useLoginShell
        self.shell = shell
        self.shellTimeout = shellTimeout
        self.rememberedPathKey = rememberedPathKey
    }

    /// The quick checks only: the well-known paths and the path the shell reported earlier.
    /// Safe on the main thread.
    public func locateWithoutShell() -> URL? {
        knownCandidate() ?? rememberedPath()
    }

    private func knownCandidate() -> URL? {
        candidates.first { Self.isExecutable($0.path) }
    }

    private func rememberedPath() -> URL? {
        guard let key = rememberedPathKey, let path = UserDefaults.standard.string(forKey: key),
              Self.isExecutable(path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// May block for up to twice `shellTimeout`; not for the main thread.
    public func locate() -> URL? {
        if case .found(let url) = lookUp() { return url }
        return nil
    }

    func lookUp() -> Answer {
        if let known = knownCandidate() { return .found(known) }
        guard useLoginShell else { return .notFound }
        let answer = cache.value(retryMissAfter: Self.missRetryInterval) {
            let answer = lookUpInLoginShell()
            // Not on PATH any more, but a binary that is still there still works (e.g. the
            // default node version changed). Cached as found, so Refresh doesn't run the
            // user's profile again for a path that is already known to work.
            if answer == .notFound, let remembered = rememberedPath() { return .found(remembered) }
            return answer
        }
        switch answer {
        case .found(let url):
            if let key = rememberedPathKey { UserDefaults.standard.set(url.path, forKey: key) }
            return answer
        case .notFound:
            // Reached only when the remembered file is gone too (see above): forget it.
            if let key = rememberedPathKey { UserDefaults.standard.removeObject(forKey: key) }
            return answer
        case .unknown:
            // No answer this time; the path that worked before is the best guess.
            return rememberedPath().map(Answer.found) ?? answer
        }
    }

    /// `locate()` for async code. The shell lookup blocks its thread for a long time, so it runs
    /// on a Dispatch queue instead of stalling a Swift concurrency thread.
    /// - Returns: the path, or nil when Codex is definitely not installed.
    /// - Throws: `UsageClientError.codexLookupFailed` when the shell gave no answer, so a slow
    ///   profile isn't reported as "not installed"; `CancellationError` when the caller is
    ///   cancelled (at once; the lookup itself finishes in the background and is cached).
    public func locateInBackground() async throws -> URL? {
        let once = ResumeOnce<Answer?>()
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.wait(with: continuation)
                // Nobody is waiting for the answer of a cancelled request: don't start a shell.
                guard !Task.isCancelled else { return once.resume(nil) }
                // One lookup for all who wait: each caller with a thread of its own would sit
                // blocked on the cache's lock for as long as a slow shell takes.
                background.join(once) { lookUp() }
            }
        } onCancel: {
            once.resume(nil)
        }
        switch answer {
        case .found(let url)?: return url
        case .notFound?: return nil
        case .unknown?: throw UsageClientError.codexLookupFailed
        case nil: throw CancellationError()
        }
    }

    /// Makes the next lookup ask the shell again unless it already has a path that still
    /// works. For a refresh the user asked for, e.g. right after installing Codex. A found,
    /// working path is kept: asking again would run the user's profile on every click only to
    /// get an answer that is no better.
    public func askShellAgain() {
        cache.forget()
    }

    /// How many times the shell has been asked so far (cached answers don't count). Lets a
    /// caller that limits its attempts tell a new "no answer" from the cached one repeated
    /// during the pause after a failure. Never blocks.
    public var shellLookupsFinished: Int {
        cache.lookupsFinished
    }

    /// `isExecutableFile` alone is also true for a folder one may enter.
    fileprivate static func isExecutable(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue && FileManager.default.isExecutableFile(atPath: path)
    }

    /// Asks a plain login shell first and an interactive one only if that finds nothing.
    /// - Plain (`-lc`) reads ~/.zprofile and is safe with any ~/.zshrc.
    /// - Interactive (`-ilc`) also reads ~/.zshrc, where PATH for nvm, volta, asdf and the like
    ///   is usually set. It can't be the only attempt: a ~/.zshrc ending in `exec fish` or
    ///   `exec tmux` never gets to answer.
    /// Blocks the caller for up to twice `shellTimeout`, so it must not run on the main thread.
    private func lookUpInLoginShell() -> Answer {
        switch ask(shellFlags: "-lc") {
        case .found(let url): return .found(url)
        // A plain shell that hangs or breaks won't do better with more of the profile loaded.
        case .noAnswer, .failed: return .unknown
        case .notFound: break
        }
        switch ask(shellFlags: "-ilc") {
        case .found(let url): return .found(url)
        case .notFound: return .notFound
        // Decision: no answer from this run is "unknown", whether the shell timed out or ran
        // to the end without getting to the command (`exec tmux` or an error early in
        // ~/.zshrc). ~/.zshrc is where nvm and the like put codex on PATH, so the plain
        // shell's "no" proves nothing, and "not installed" would be a wrong claim. The price:
        // a user whose ~/.zshrc always replaces the shell sees "the shell did not answer"
        // instead; with the pill hidden the search gives up after a few tries.
        case .noAnswer, .failed: return .unknown
        }
    }

    private enum ShellRun {
        case found(URL)
        case notFound
        /// The shell exited without printing the answer line.
        case noAnswer
        /// The shell could not be started, or timed out before printing the answer line.
        case failed
    }

    /// One shell run, limited to `shellTimeout`. The limit is generous because an interactive
    /// profile (oh-my-zsh, nvm) can take seconds to load.
    private func ask(shellFlags: String) -> ShellRun {
        // Output goes to a file, not a pipe: a pipe is only readable to the end once every
        // process a profile script started has exited, which may be never.
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aipacebar-codex-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        // `whence -p` looks only at PATH; `command -v` would report an alias or function
        // named codex from ~/.zshrc instead of the binary. The answer is printed after a marker
        // (empty when there is no codex), because profile scripts print lines of their own,
        // before the command (banners) and after it (~/.zlogout).
        let command = "print -r -- \"\(Self.answerMarker)$(whence -p codex)\""
        guard let pid = spawnShell([shell.path, shellFlags, command], outputPath: outputURL.path) else { return .failed }

        let deadline = Date().addingTimeInterval(shellTimeout)
        var status: Int32 = 0
        while true {
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid { break }
            if result < 0, errno != EINTR { return .failed }
            if Date() >= deadline {
                // The whole group: the shell and whatever its profile started and left hanging.
                // SIGKILL, not SIGTERM: an interactive zsh ignores SIGTERM and would stay behind.
                // The shell hasn't been waited for yet, so its pid can't belong to anyone else.
                kill(-pid, SIGKILL)
                kill(pid, SIGKILL)
                while waitpid(pid, &status, 0) < 0, errno == EINTR {}
                // The answer may be in the file all the same: the command runs before ~/.zlogout
                // and exit traps, and a shell that hangs there has already answered.
                return answer(in: outputURL) ?? .failed
            }
            usleep(20_000)
        }
        // After a normal exit the group is left alone: what the profile started on purpose
        // (an agent, a daemon) must keep running.
        // No marker line means the command never ran (the profile failed, or replaced the shell
        // with `exec fish`), which says nothing about Codex.
        return answer(in: outputURL) ?? .noAnswer
    }

    /// Starts the shell in a session and process group of its own, so a timeout can kill it together with
    /// the programs its profile started (Process can't do that). stdin is /dev/null, so a
    /// profile that waits for input gets end-of-file instead of hanging; stdout goes to the file.
    private func spawnShell(_ arguments: [String], outputPath: String) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }

        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, outputPath, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        // SETSID: a session of its own, which is also a process group of its own (what the
        // timeout kills). A group alone is not enough: started from a terminal, an interactive
        // zsh in a background group of that terminal's session is stopped as soon as it
        // touches the tty, and would sit there until the timeout.
        // CLOEXEC_DEFAULT: the shell gets the three descriptors above and none of the app's.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let environment = shellEnvironment ?? ProcessInfo.processInfo.environment
        let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        guard posix_spawn(&pid, arguments[0], &actions, &attributes, argv, envp) == 0 else { return nil }
        return pid
    }

    /// The answer the shell wrote, or nil when the file has no answer line (or can't be read).
    private func answer(in outputURL: URL) -> ShellRun? {
        guard let data = try? Data(contentsOf: outputURL) else { return nil }
        let marked = String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix(Self.answerMarker) }
        guard let marked else { return nil }
        let path = String(marked.dropFirst(Self.answerMarker.count))
        guard path.hasPrefix("/"), Self.isExecutable(path) else { return .notFound }
        return .found(URL(fileURLWithPath: path))
    }
}

/// Remembers what the shell said. A found path is reused while it stays executable and a
/// definite miss is retried after `retryMissAfter`.
///
/// `unknown` (the shell hung or failed) is retried soon the first time, so one slow start isn't
/// held against Codex for long, and then with a growing pause: a profile that always hangs
/// costs a full timeout and may leave a process behind on every attempt.
private final class ShellLookupCache: @unchecked Sendable {
    private static let firstUnknownPause: TimeInterval = 60
    private static let longestUnknownPause: TimeInterval = 30 * 60

    private let lock = NSLock()
    private var entry: (answer: CodexLocator.Answer, checkedAt: Date, retryAfter: TimeInterval)?
    private var unknownsInARow = 0
    /// Guarded by its own lock: `forget()` is called from the main thread and must not wait
    /// for `lock`, which is held for the length of a shell lookup.
    private let forgetLock = NSLock()
    private var forgetRequested = false
    /// Under `forgetLock` too, for the same reason: read from the main thread.
    private var finished = 0

    var lookupsFinished: Int {
        forgetLock.lock()
        defer { forgetLock.unlock() }
        return finished
    }

    /// Takes effect at the next `value` call, or at the end of the lookup that is running now.
    /// A found path is never dropped while it stays executable. A request that arrives during
    /// a lookup repeats it only after a "not found": that answer may predate an install the
    /// user has just finished. After "no answer" it is not repeated, or a hanging profile would
    /// cost a second full timeout on the spot.
    func forget() {
        forgetLock.lock()
        forgetRequested = true
        forgetLock.unlock()
    }

    private func takeForgetRequest() -> Bool {
        forgetLock.lock()
        defer { forgetLock.unlock() }
        let requested = forgetRequested
        forgetRequested = false
        return requested
    }

    /// The lock is held during the lookup on purpose: callers arriving meanwhile wait for its
    /// answer instead of each starting a shell.
    func value(retryMissAfter: TimeInterval, lookUp: () -> CodexLocator.Answer) -> CodexLocator.Answer {
        lock.lock()
        defer { lock.unlock() }
        if takeForgetRequest() {
            if case .found = entry?.answer {} else { entry = nil }
            unknownsInARow = 0
        }
        if let entry {
            switch entry.answer {
            case .found(let url):
                if CodexLocator.isExecutable(url.path) { return entry.answer }
            case .notFound, .unknown:
                if Date().timeIntervalSince(entry.checkedAt) < entry.retryAfter { return entry.answer }
            }
        }
        var answer = counted(lookUp)
        // Always taken here, so a request made during the lookup can't outlive it and throw
        // away this fresh answer at the next call.
        if takeForgetRequest(), answer == .notFound { answer = counted(lookUp) }
        switch answer {
        case .found:
            unknownsInARow = 0
            entry = (answer, Date(), 0)
        case .notFound:
            unknownsInARow = 0
            entry = (answer, Date(), retryMissAfter)
        case .unknown:
            // 1, 2, 4, 8 ... minutes, up to the longest pause.
            let pause = min(Self.firstUnknownPause * pow(2, Double(unknownsInARow)), Self.longestUnknownPause)
            unknownsInARow += 1
            entry = (answer, Date(), pause)
        }
        return answer
    }

    private func counted(_ lookUp: () -> CodexLocator.Answer) -> CodexLocator.Answer {
        let answer = lookUp()
        forgetLock.lock()
        finished += 1
        forgetLock.unlock()
        return answer
    }
}

/// Runs one lookup at a time on a Dispatch queue and hands its answer to everyone who asked
/// while it ran. A waiter that was cancelled meanwhile has been answered already and ignores it.
private final class SharedLookup: @unchecked Sendable {
    private let lock = NSLock()
    /// nil while no lookup is running.
    private var waiters: [ResumeOnce<CodexLocator.Answer?>]?

    func join(_ waiter: ResumeOnce<CodexLocator.Answer?>, lookUp: @escaping @Sendable () -> CodexLocator.Answer) {
        lock.lock()
        if waiters != nil {
            waiters?.append(waiter)
            lock.unlock()
            return
        }
        waiters = [waiter]
        lock.unlock()
        DispatchQueue.global(qos: .utility).async {
            let answer = lookUp()
            self.lock.lock()
            let waiting = self.waiters ?? []
            self.waiters = nil
            self.lock.unlock()
            waiting.forEach { $0.resume(answer) }
        }
    }
}

/// Hands one value to a continuation, whichever of several sources offers it first, and
/// whether the offer comes before or after the continuation is ready.
private final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var early: [Value] = []
    private var finished = false

    func wait(with continuation: CheckedContinuation<Value, Never>) {
        lock.lock()
        if let value = early.first {
            early = []
            lock.unlock()
            continuation.resume(returning: value)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func resume(_ value: Value) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        if let continuation {
            self.continuation = nil
            lock.unlock()
            continuation.resume(returning: value)
        } else {
            early = [value]
            lock.unlock()
        }
    }
}
