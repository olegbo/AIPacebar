# Graph Report - AIPacebar  (2026-12-03)

## Corpus Check
- 49 files · ~24,652 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 10 file(s) not represented in the graph (top: (none) 3, .strings 2, .entitlements 2)

## Summary
- 741 nodes · 1496 edges · 35 communities (23 shown, 12 thin omitted)
- Extraction: 88% EXTRACTED · 12% INFERRED · 0% AMBIGUOUS · INFERRED: 184 edges (avg confidence: 0.84)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `e4d6fc32`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- AppDelegate
- UsageClientError
- WorkSchedule
- Foundation
- ProviderState
- CodexUsageClient
- StoreExampleCard
- OAuthCredentials
- .text
- base
- steps
- Mac App Store listing and review
- WeekProgress
- Decodable
- StoreAccess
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
- .hours

## God Nodes (most connected - your core abstractions)
1. `AppDelegate` - 53 edges
2. `WorkSchedule` - 38 edges
3. `CodexLocator` - 33 edges
4. `CodexLocatorTests` - 30 edges
5. `UsageClientError` - 29 edges
6. `ProviderState` - 26 edges
7. `BarLayout` - 26 edges
8. `ProviderID` - 24 edges
9. `AppLanguage` - 23 edges
10. `base` - 23 edges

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

## Communities (35 total, 12 thin omitted)

### Community 0 - "AppDelegate"
Cohesion: 0.05
Nodes (11): AppDelegate, PillItem, BarLayout, .options, .pills, ProviderID, .badge, claude (+3 more)

### Community 1 - "UsageClientError"
Cohesion: 0.07
Nodes (20): UsageClientError, claudeAPI, claudeAPITokenMissing, claudeAPIUnauthorized, claudeFolderUnavailable, claudeSnapshotExpired, claudeSnapshotInvalid, claudeSnapshotMissing (+12 more)

### Community 2 - "WorkSchedule"
Cohesion: 0.07
Nodes (11): SettingsStore, Key, WorkSchedule, .isOvernight, .isRoundTheClock, SettingsStoreTests, WeekProgressTests, date() (+3 more)

### Community 3 - "Foundation"
Cohesion: 0.06
Nodes (13): AppKit, Foundation, os, CaptureStoreScreenshot, PreviewActions, Sentry, StoreAccessError, bookmarkFailed (+5 more)

### Community 4 - "ProviderState"
Cohesion: 0.16
Nodes (3): ClaudeUsageClient, .defaultSnapshotURL, ClaudeUsageClientTests

### Community 5 - "CodexUsageClient"
Cohesion: 0.12
Nodes (10): AppServerSession, CodexDevicePrompt, CodexLaunch, bundled, external, CodexUsageClient, LoginCompletion, LineBuffer (+2 more)

### Community 6 - "StoreExampleCard"
Cohesion: 0.10
Nodes (5): StatusImage, Row, StoreExampleCard, .isFlipped, StoreWelcomeView

### Community 7 - "OAuthCredentials"
Cohesion: 0.11
Nodes (7): ClaudeAPIClient, ClaudeCredentialsSource, CredentialsSource, OAuthCredentials, ClaudeAPIClientTests, ClaudeCredentialsSourceTests, StubCredentials

### Community 8 - ".text"
Cohesion: 0.11
Nodes (8): AppLanguage, english, .locale, russian, Formatting, .title, AppLanguageTests, FormattingTests

### Community 9 - "base"
Cohesion: 0.10
Nodes (21): ASSETCATALOG_COMPILER_APPICON_NAME, CODE_SIGN_ENTITLEMENTS, CODE_SIGNING_ALLOWED, CURRENT_PROJECT_VERSION, DEBUG_INFORMATION_FORMAT, ENABLE_HARDENED_RUNTIME, ENABLE_USER_SCRIPT_SANDBOXING, GENERATE_INFOPLIST_FILE (+13 more)

### Community 10 - "steps"
Cohesion: 0.10
Nodes (19): jobs, macos, runs-on, steps, name, on, pull_request, push (+11 more)

### Community 11 - "Mac App Store listing and review"
Cohesion: 0.11
Nodes (15): English (U.S.), Mac App Store listing and review, Review notes, Sample snapshot for import testing, Русский, Privacy policy (English), Конфиденциальность AIPacebar, GitHub (+7 more)

### Community 12 - "WeekProgress"
Cohesion: 0.13
Nodes (11): WeekProgress, .elapsedDays, .elapsedFraction, .paceDays, Status, overPace, slightlyOver, underPace (+3 more)

### Community 13 - "Decodable"
Cohesion: 0.13
Nodes (10): Snapshot, CodingKeys, percentage, reset, CodexRateLimits, Result, Snapshot, Window (+2 more)

### Community 14 - "StoreAccess"
Cohesion: 0.16
Nodes (9): logFailure(), StoreAccess, .codexClient, .exportFolder, FolderSelection, cancelled, connected, connectedWithoutSnapshot (+1 more)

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
Cohesion: 0.05
Nodes (14): ServiceManagement, DemoUsageProvider, ProviderState, .hasFreshData, .loading, .provider, .staleSince, ClaudeLiveClient (+6 more)

## Knowledge Gaps
- **64 isolated node(s):** `ServiceManagement`, `.provider`, `.hasFreshData`, `claude`, `codex` (+59 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 230 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **12 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `WorkSchedule` connect `WorkSchedule` to `AppDelegate`, `Foundation`, `ProviderState`, `.hours`, `.text`, `WeekProgress`, `CodexLocator`?**
  _High betweenness centrality (0.096) - this node is a cross-community bridge._
- **Are the 2 inferred relationships involving `AppDelegate` (e.g. with `SettingsStore` and `.loadSchedule()`) actually correct?**
  _`AppDelegate` has 2 INFERRED edges - model-reasoned connections that need verification._
- **What connects `ServiceManagement`, `.provider`, `.hasFreshData` to the rest of the system?**
  _64 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `AppDelegate` be split into smaller, more focused modules?**
  _Cohesion score 0.05063291139240506 - nodes in this community are weakly interconnected._
- **Why does `AppDelegate` connect `AppDelegate` to `WorkSchedule`, `Foundation`, `ProviderState`, `StoreAccess`?**
  _High betweenness centrality (0.093) - this node is a cross-community bridge._
- **Are the 12 inferred relationships involving `WorkSchedule` (e.g. with `.tooltipMentionsUsageAndWorkPace()` and `.equalHoursSavedByOlderVersionKeepTheCalendarPace()`) actually correct?**
  _`WorkSchedule` has 12 INFERRED edges - model-reasoned connections that need verification._
- **Should `UsageClientError` be split into smaller, more focused modules?**
  _Cohesion score 0.07308377896613191 - nodes in this community are weakly interconnected._