# Keep the last 50 log messages in memory (DatadogLogs)

## Summary

- Added the internal `RecentLogs` type (`DatadogLogs/Sources/Log/RecentLogs.swift`). It is a fixed-size ring buffer that holds 50 items by default. Each item is a `RecentLog` (`date`, `level`, `message`). A `ReadWriteLock` protects it, following the same pattern as `SynchronizedTags` and `SynchronizedAttributes`. `record(_:)` adds a message and drops the oldest one when the buffer is full. `getLogs()` returns a copy, oldest first.
- `LogsFeature` owns one `RecentLogs` instance, so all loggers created in the same core share it. A later PR can read it with `core.get(feature: LogsFeature.self)?.recentLogs`.
- `RemoteLogger` records each message on the caller's thread, right after the sampling and threshold checks and before the asynchronous event-write. "In order" means the order in which `record` calls take the lock. Each thread's messages stay in the order that thread logged them. When several threads log at once, dates may be slightly out of order, because each date is read before the lock is taken.
- `RemoteLogger.init` has a new required `recentLogs: RecentLogs?` parameter. `Logger.create` passes the feature's instance, and the existing tests pass `nil`.

## Decisions to review

1. **Which messages are recorded.** Only messages that the `RemoteLogger` actually sends are recorded: they passed `remoteSampleRate` and `remoteLogThreshold`. Messages that are sampled out or below the threshold are not recorded. Messages that the `eventMapper` later drops are still recorded, because the mapper runs asynchronously. Recording there would lose the caller's order.
2. **Console-only loggers are not recorded.** This covers `remoteSampleRate: 0` with `consoleLogFormat` set. When a logger is both remote and console (`CombinedLogger`), only the remote part records, so no message is recorded twice.
3. If the crash-report PR needs every message instead, including sampled-out, below-threshold or console-only ones, the recording point would move to `Logger`/`CombinedLogger`.

## Not done / needs action

- **The new files are not registered in `Datadog/Datadog.xcodeproj/project.pbxproj`.** The repo's `xcode-file-management` skill requires the Xcode MCP tools for this and forbids editing `.pbxproj` by hand, and Xcode is not available here. SPM finds the files automatically, but someone must add them with Xcode before merging:
  - `DatadogLogs/Sources/Log/RecentLogs.swift` → the DatadogLogs targets (next to `SynchronizedTags.swift`)
  - `DatadogLogs/Tests/Log/RecentLogsTests.swift` → the DatadogLogs test targets (next to `SynchronizedTagsTests.swift`)
- Nothing was built or run (no Xcode in this environment).

## Tests added

- `RecentLogsTests`: empty buffer, below / at / above capacity, the default of 50, returned arrays are copies, capacity of zero or less, concurrent record and read, and many threads recording at once while each thread's order is kept.
- `RemoteLoggerTests`: messages are recorded with date, level and text (including the internal `log` path); nothing is recorded below the threshold or when sampled out.
- `LoggerTests`: loggers from the same core share the buffer (including a remote + console `CombinedLogger`, with no duplicates); 10 loggers on 10 threads at once give exactly 50 messages, and each thread's messages stay in order.

## Files changed

- `DatadogLogs/Sources/Log/RecentLogs.swift` (new)
- `DatadogLogs/Sources/Feature/LogsFeature.swift`
- `DatadogLogs/Sources/RemoteLogger.swift`
- `DatadogLogs/Sources/Logger.swift`
- `DatadogLogs/Tests/Log/RecentLogsTests.swift` (new)
- `DatadogLogs/Tests/RemoteLoggerTests.swift`
- `DatadogLogs/Tests/LoggerTests.swift`
- `EVAL_REPORT.md` (new)
