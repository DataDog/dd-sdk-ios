# EVAL_REPORT

## Summary

DatadogLogs now keeps the last 50 log messages in memory, so a later PR can attach them to crash reports.

- New internal type `RecentLogMessages` (`DatadogLogs/Sources/Log/RecentLogMessages.swift`): a fixed-size ring buffer (default capacity 50) of `Message` values (message text, `LogLevel`, `Date`). The buffer is guarded by the existing `ReadWriteLock` from `DatadogInternal`, following the same pattern as `SynchronizedTags` and `SynchronizedAttributes`. `record(_:)` drops the oldest message when the buffer is full. `messages()` returns a copy in order, oldest first.
- `LogsFeature` owns one shared instance (`recentLogMessages`). `Logger.create` passes it to each `RemoteLogger`, so every logger writes to the same buffer.
- `RemoteLogger` records a message in the same callback where it hands the log to the writer. Two consequences:
  - Only logs that are actually sent are recorded. Logs filtered out by the threshold or the sampler, or dropped by the `LogEventMapper`, are not recorded.
  - The recorded text is the message **after** the customer's `LogEventMapper`, so the buffer never keeps text the customer scrubbed. This matters because the buffer will end up in crash reports.
  - The recorded date is the date of the sent log event (`log.date`, which already includes the server time offset), so it matches the log in Datadog.
- Console-only loggers (`remoteSampleRate: 0`) send nothing to Datadog, so they record nothing.
- I added a short entry to `LOGS_FEATURE.md`.

## Tests (not run: no Xcode in this environment)

- `RecentLogMessagesTests`: empty buffer, fewer/exactly/more messages than capacity, default capacity of 50, kept fields, `messages()` returns a copy, non-positive capacity, and concurrent record/read from many threads.
- `RemoteLoggerTests`: messages are recorded with level and date; logs below threshold, sampled out, or dropped by the mapper are not recorded; a message changed by the mapper is recorded as changed; four loggers sharing one buffer log concurrently from many threads (exactly 50 unique messages are kept).
- `LoggerTests`: two loggers from `Logger.create` record into the feature's shared buffer.
- The 21 existing `RemoteLogger(...)` call sites in `RemoteLoggerTests` now pass the new `recentLogMessages:` argument.

## Notes for the reviewer

- The Xcode MCP tools are not available here, so I added the two new files to `Datadog/Datadog.xcodeproj/project.pbxproj` by hand. I copied the entries for `SynchronizedTags.swift` and `SynchronizedTagsTests.swift` (same groups and build phases) and used new unique IDs. Please check this in Xcode.
- Nothing was compiled or run.

## Files changed

- `DatadogLogs/Sources/Log/RecentLogMessages.swift` (new)
- `DatadogLogs/Sources/Feature/LogsFeature.swift`
- `DatadogLogs/Sources/RemoteLogger.swift`
- `DatadogLogs/Sources/Logger.swift`
- `DatadogLogs/Tests/Log/RecentLogMessagesTests.swift` (new)
- `DatadogLogs/Tests/RemoteLoggerTests.swift`
- `DatadogLogs/Tests/LoggerTests.swift`
- `DatadogLogs/LOGS_FEATURE.md`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
