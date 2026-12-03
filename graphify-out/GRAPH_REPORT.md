# Graph Report - AIPacebar  (2026-12-03)

## Corpus Check
- 49 files · ~26,244 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 10 file(s) not represented in the graph (top: (none) 3, .strings 2, .entitlements 2)

## Summary
- 770 nodes · 1574 edges · 39 communities (23 shown, 16 thin omitted)
- Extraction: 88% EXTRACTED · 12% INFERRED · 0% AMBIGUOUS · INFERRED: 192 edges (avg confidence: 0.84)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `30804a72`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- AppDelegate
- ClaudeAPIClientTests.swift
- WorkSchedule
- Foundation
- Decodable
- CodexUsageClient
- UsageClientError
- WeekProgress
- StoreExampleCard
- base
- steps
- Mac App Store listing and review
- .text
- .hours
- CodexAppServerClientTests
- StoreAccess
- Sendable
- AppServerSession
- CodexLocator
- AIPacebar
- project.yml
- AIPacebar
- postBuildScripts
- options
- UsageCore
- package-release.sh
- prepare-store.sh
- upload-store-symbols.sh
- Package.swift
- archive-store.sh
- build-app.sh
- build-icons.sh
- capture-store-screenshot.sh script
- embed-store-helper.sh
- export-store.sh
- test-claude-export.sh
- ProviderState
- .parse
- .init

## God Nodes (most connected - your core abstractions)
1. `AppDelegate` - 53 edges
2. `WorkSchedule` - 38 edges
3. `CodexLocator` - 33 edges
4. `CodexLocatorTests` - 30 edges
5. `UsageClientError` - 30 edges
6. `ProviderState` - 28 edges
7. `BarLayout` - 26 edges
8. `LimitWindow` - 25 edges
9. `ProviderID` - 24 edges
10. `AppLanguage` - 23 edges

## Surprising Connections (you probably didn't know these)
- `StubCredentials` --references--> `Result`  [EXTRACTED]
  Tests/UsageCoreTests/ClaudeAPIClientTests.swift → Sources/UsageCore/CodexRateLimits.swift
- `StubProvider` --references--> `Result`  [EXTRACTED]
  Tests/UsageCoreTests/ClaudeAPIClientTests.swift → Sources/UsageCore/CodexRateLimits.swift
- `WeekProgressTests` --calls--> `WorkSchedule`  [INFERRED]
  Tests/UsageCoreTests/WeekProgressTests.swift → Sources/UsageCore/WorkSchedule.swift
- `WorkScheduleDaylightSavingTests` --calls--> `WorkSchedule`  [INFERRED]
  Tests/UsageCoreTests/WorkScheduleTests.swift → Sources/UsageCore/WorkSchedule.swift
- `WorkScheduleTests` --calls--> `WorkSchedule`  [INFERRED]
  Tests/UsageCoreTests/WorkScheduleTests.swift → Sources/UsageCore/WorkSchedule.swift

## Import Cycles
- None detected.

## Communities (39 total, 16 thin omitted)

### Community 0 - "AppDelegate"
Cohesion: 0.05
Nodes (11): AppDelegate, PillItem, BarLayout, .options, .pills, ProviderID, .badge, claude (+3 more)

### Community 2 - "WorkSchedule"
Cohesion: 0.07
Nodes (11): SettingsStore, Key, WorkSchedule, .isOvernight, .isRoundTheClock, SettingsStoreTests, WeekProgressTests, date() (+3 more)

### Community 3 - "Foundation"
Cohesion: 0.08
Nodes (13): AppKit, Foundation, os, CaptureStoreScreenshot, PreviewActions, Sentry, StoreAccessError, bookmarkFailed (+5 more)

### Community 4 - "Decodable"
Cohesion: 0.17
Nodes (7): Lenient, CodexRateLimits, Result, Snapshot, Window, AccountRead, Account

### Community 5 - "CodexUsageClient"
Cohesion: 0.21
Nodes (6): CodexDevicePrompt, CodexLaunch, bundled, external, CodexUsageClient, LoginCompletion

### Community 6 - "UsageClientError"
Cohesion: 0.10
Nodes (19): UsageClientError, claudeAPI, claudeAPITokenMissing, claudeAPIUnauthorized, claudeFolderUnavailable, claudeSnapshotExpired, claudeSnapshotInvalid, claudeSnapshotMissing (+11 more)

### Community 7 - "WeekProgress"
Cohesion: 0.13
Nodes (11): WeekProgress, .elapsedDays, .elapsedFraction, .paceDays, Status, overPace, slightlyOver, underPace (+3 more)

### Community 8 - "StoreExampleCard"
Cohesion: 0.10
Nodes (5): StatusImage, Row, StoreExampleCard, .isFlipped, StoreWelcomeView

### Community 9 - "base"
Cohesion: 0.10
Nodes (21): ASSETCATALOG_COMPILER_APPICON_NAME, CODE_SIGN_ENTITLEMENTS, CODE_SIGNING_ALLOWED, CURRENT_PROJECT_VERSION, DEBUG_INFORMATION_FORMAT, ENABLE_HARDENED_RUNTIME, ENABLE_USER_SCRIPT_SANDBOXING, GENERATE_INFOPLIST_FILE (+13 more)

### Community 10 - "steps"
Cohesion: 0.10
Nodes (19): jobs, macos, runs-on, steps, name, on, pull_request, push (+11 more)

### Community 11 - "Mac App Store listing and review"
Cohesion: 0.11
Nodes (15): English (U.S.), Mac App Store listing and review, Review notes, Sample snapshot for import testing, Русский, Privacy policy (English), Конфиденциальность AIPacebar, GitHub (+7 more)

### Community 12 - ".text"
Cohesion: 0.06
Nodes (16): logFailure(), ProviderState, .fallbackLine, .hasFreshData, .loading, .problemLines, .provider, .staleSince (+8 more)

### Community 15 - "StoreAccess"
Cohesion: 0.08
Nodes (14): StoreAccess, .codexClient, .exportFolder, FolderSelection, cancelled, connected, connectedWithoutSnapshot, .hasClaudeFolder (+6 more)

### Community 16 - "Sendable"
Cohesion: 0.07
Nodes (9): BoundedProcess, ClaudeAPIClient, ClaudeCredentialsSource, CredentialsSource, OAuthCredentials, BoundedProcessTests, ClaudeAPIClientTests, ClaudeCredentialsSourceTests (+1 more)

### Community 18 - "CodexLocator"
Cohesion: 0.06
Nodes (17): CodexLocator, Answer, found, notFound, unknown, .shellLookupsFinished, ShellRun, failed (+9 more)

### Community 19 - "AIPacebar"
Cohesion: 0.20
Nodes (10): dependencies, platform, settings, sources, type, package, target, buildPhase (+2 more)

### Community 20 - "project.yml"
Cohesion: 0.25
Nodes (7): name, packages, Sentry, exactVersion, url, settings, targets

### Community 21 - "AIPacebar"
Cohesion: 0.33
Nodes (6): archive, build, config, targets, schemes, AIPacebar

### Community 22 - "postBuildScripts"
Cohesion: 0.33
Nodes (6): postBuildScripts, basedOnDependencyAnalysis, inputFiles, name, outputFiles, script

### Community 23 - "options"
Cohesion: 0.40
Nodes (5): macOS, options, deploymentTarget, developmentLanguage, minimumXcodeGenVersion

### Community 24 - "UsageCore"
Cohesion: 0.40
Nodes (5): UsageCore, platform, settings, sources, type

### Community 36 - "ProviderState"
Cohesion: 0.09
Nodes (9): ServiceManagement, DemoUsageProvider, ClaudeLiveClient, FallbackWindow, LimitWindow, UsageProvider, ClaudeLiveClientTests, StubProvider (+1 more)

### Community 38 - ".init"
Cohesion: 0.36
Nodes (3): LineBuffer, LineCount, .value

## Knowledge Gaps
- **65 isolated node(s):** `ServiceManagement`, `.pills`, `.badge`, `claude`, `codex` (+60 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 226 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **16 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `WorkSchedule` connect `WorkSchedule` to `AppDelegate`, `WeekProgress`, `StoreExampleCard`, `.text`, `.hours`, `Sendable`?**
  _High betweenness centrality (0.095) - this node is a cross-community bridge._
- **Are the 2 inferred relationships involving `AppDelegate` (e.g. with `SettingsStore` and `.loadSchedule()`) actually correct?**
  _`AppDelegate` has 2 INFERRED edges - model-reasoned connections that need verification._
- **What connects `ServiceManagement`, `.pills`, `.badge` to the rest of the system?**
  _65 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `AppDelegate` be split into smaller, more focused modules?**
  _Cohesion score 0.05328005328005328 - nodes in this community are weakly interconnected._
- **Why does `AppDelegate` connect `AppDelegate` to `WorkSchedule`, `Foundation`, `ProviderState`, `.text`?**
  _High betweenness centrality (0.086) - this node is a cross-community bridge._
- **Are the 12 inferred relationships involving `WorkSchedule` (e.g. with `.tooltipMentionsUsageAndWorkPace()` and `.equalHoursSavedByOlderVersionKeepTheCalendarPace()`) actually correct?**
  _`WorkSchedule` has 12 INFERRED edges - model-reasoned connections that need verification._
- **Should `WorkSchedule` be split into smaller, more focused modules?**
  _Cohesion score 0.06586538461538462 - nodes in this community are weakly interconnected._