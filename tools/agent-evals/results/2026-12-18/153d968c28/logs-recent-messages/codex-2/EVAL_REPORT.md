# Evaluation report

Added an internal, thread-safe `LogMessageBuffer` that retains the latest 50 message texts, levels, and dates. Appending and evicting happen under one existing `ReadWriteLock`; snapshots are independent values in oldest-first recording order. Each Logs feature owns a buffer shared by its loggers and isolated from other SDK instances.

`Logger.create` now records messages once before forwarding to remote or console output, including cross-platform logging and critical completions. Recording also works when outputs are disabled or a message is below the remote threshold. Loggers created without SDK/Logs initialization remain no-ops. Crash-report attachment is left for the later PR.

Added tests for retention, eviction, ordering, duplicate messages, snapshot independence, shared and isolated buffers, logging entry points, and concurrent logging/snapshot reads across ten loggers. Updated existing factory assertions and a date-sensitive integration fixture to accommodate recording without changing its expected log dates.

Validation: reviewed source, synchronization, call sites, Objective-C forwarding, and existing Xcode target membership. No builds or tests were attempted, as instructed; compilation and test execution remain unverified. No network or git commands were used. Swift additions remain in existing files, so project registration changes are unnecessary.

Files changed:

- `DatadogLogs/Sources/Logger.swift`
- `DatadogLogs/Sources/Feature/LogsFeature.swift`
- `DatadogLogs/Tests/LoggerTests.swift`
- `DatadogCore/Tests/Datadog/LoggerTests.swift`
- `EVAL_REPORT.md`
