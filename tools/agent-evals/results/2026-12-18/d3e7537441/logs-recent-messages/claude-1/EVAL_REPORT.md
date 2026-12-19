# EVAL_REPORT

## Summary

Added an in-memory buffer of the 50 most recent log messages to DatadogLogs, so a later PR can attach them to crash reports.

- `RecentLogMessages` (internal, `Sendable`) is a fixed-size ring buffer (default capacity 50) protected by `ReadWriteLock` from DatadogInternal. Writes take the write lock once. `messages()` returns a copy of the messages, oldest first. Each entry is a `RecentLogMessage` holding the message text, level and date.
- `LogsFeature` owns one shared instance (`recentLogMessages`), so messages from all loggers go into the same buffer.
- `RemoteLogger` records each message on the calling thread, using the same `date` as the log event. It records only after the sampling and threshold checks pass, so the buffer holds only messages the logger actually sends. This covers the public API and the cross-platform `_internal` paths. `Logger.create` passes the feature's buffer to the logger. The new init parameter defaults to `nil`, so the existing `RemoteLogger(...)` calls in tests did not need changes.

## Judgment calls (not confirmed with anyone)

- **Which messages count as "sent":** messages dropped by sampling or by `remoteLogThreshold` are not recorded. Messages later dropped by the user's `logEventMapper` are still recorded, because the mapper runs asynchronously. Messages from console-only loggers (`remoteSampleRate: 0`) are not recorded. If the crash-report breadcrumbs should include every message the app logs, no matter whether it is sampled, move the `record` call above the sampler guard in `RemoteLogger.internalLog`.
- **Xcode project registration:** the Xcode MCP tools required by the `xcode-file-management` skill are not available here. I created the files directly and added entries to `Datadog/Datadog.xcodeproj/project.pbxproj` by hand. The new entries copy the existing `SynchronizedTags.swift` and `SynchronizedTagsTests.swift` entries (file reference, build file, `Log` group, and the DatadogLogs / DatadogLogsTests Sources phases), with new unique IDs. Someone should open the project in Xcode to check it, or redo the registration with Xcode MCP.
- Nothing was built or run, because this environment has no Xcode.

## Tests

- `DatadogLogs/Tests/Log/RecentLogMessagesTests.swift` covers:
  - empty buffer
  - below, at and above capacity
  - keeping the last 50 of 173 messages
  - `messages()` returning a copy
  - capacity 0
  - a concurrency test: 8 threads × 1,000 messages through `DispatchQueue.concurrentPerform`, with reads mixed in. It checks for exactly 50 messages, no duplicates, order kept within each thread, and that the last message is some thread's final message.
- `RemoteLoggerTests`:
  - messages are recorded with the right text, level and date, including through the `_internal` path
  - messages below the threshold or sampled out are not recorded
- `LoggerTests`: two loggers created with `Logger.create` both record into the feature's shared buffer.

## Files changed

- `DatadogLogs/Sources/Log/RecentLogMessages.swift` (new)
- `DatadogLogs/Sources/Feature/LogsFeature.swift`
- `DatadogLogs/Sources/RemoteLogger.swift`
- `DatadogLogs/Sources/Logger.swift`
- `DatadogLogs/Tests/Log/RecentLogMessagesTests.swift` (new)
- `DatadogLogs/Tests/RemoteLoggerTests.swift`
- `DatadogLogs/Tests/LoggerTests.swift`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md` (new)
