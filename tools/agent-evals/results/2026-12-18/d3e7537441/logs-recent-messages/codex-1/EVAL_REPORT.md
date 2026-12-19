# Summary

Added an internal, thread-safe buffer holding the latest 50 log messages with their text, level, and date. Each Logs feature instance shares its buffer across its loggers. Snapshots are independent values ordered from oldest to newest recorded message; concurrent writes and eviction happen under one lock.

Logger calls are recorded once before forwarding to remote or console outputs, including messages excluded from remote upload. Public and cross-platform logging paths are covered, and critical completion behavior is preserved.

Added unit coverage for capacity and eviction, message fields, ordering, snapshot independence, multiple logger and SDK instances, output configurations, internal logging, and concurrent logging and snapshot reads. Updated an existing date test to advance its clock explicitly and verify buffered dates.

Builds and tests were not run, as requested; this environment has no Xcode. Reviewed call sites across the repository. Existing Swift files were used, so Xcode project registration needs no changes. No network or git commands were used.

# Files changed

- `DatadogLogs/Sources/Logger.swift`
- `DatadogLogs/Sources/LoggerProtocol.swift`
- `DatadogLogs/Sources/Feature/LogsFeature.swift`
- `DatadogLogs/Tests/LoggerTests.swift`
- `DatadogCore/Tests/Datadog/LoggerTests.swift`
- `EVAL_REPORT.md`
