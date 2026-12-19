# Keep the last 50 log messages in memory (DatadogLogs)

## Summary

- Added `RecentLogs` (internal), a fixed-capacity ring buffer (default 50) protected by `ReadWriteLock`
  from `DatadogInternal`. `record(message:level:date:)` adds an entry and discards the oldest one when
  the buffer is full. `entries()` returns a copy, ordered from oldest to most recent. Each `Entry` holds
  the message text, `LogLevel` and `Date`.
- `LogsFeature` owns one `RecentLogs` instance (`recentLogs`). `Logger.create` passes it to every
  `RemoteLogger`, so all loggers share it. A later PR can read it from the feature to attach the messages
  to crash reports.
- `RemoteLogger` records a message after it is written, inside the `LogEventBuilder` completion. This means:
  - logs below the threshold or not sampled are not recorded (they are not sent);
  - logs dropped by the customer's `LogEventMapper` are not recorded, and the recorded text is the message
    after mapping. If a mapper redacts PII, the redacted text is what gets kept. The level and date are
    the values captured on the caller's thread.
  - Only the remote logger records. Console-only loggers do not send anything, so they record nothing.
- Order: entries are kept in the order they are recorded. With an async mapper, that can differ slightly
  from the order of the calls, but it matches the order the logs were written.

## Tests

- `RecentLogsTests`: empty buffer, fewer than / exactly / more than capacity, the oldest entry is
  discarded, `entries()` returns a copy, capacity lower than 1 is clamped, and a thread-safety test.
  In that test, 20 threads write 500 messages each while 20 threads read at the same time. It checks
  that the buffer never holds more than 50 entries, ends with exactly 50 unique entries, and keeps each
  thread's messages in order.
- `RemoteLoggerTests`: sent logs are recorded with their level and date; logs below the threshold or
  not sampled are not recorded; event mapper changes and drops are respected; 10 loggers log
  concurrently and the buffer keeps 50 entries.
- `LoggerTests`: loggers from `Logger.create` record into the feature's shared `recentLogs`.
- The existing `RemoteLogger(...)` calls in `RemoteLoggerTests` now pass `recentLogs: RecentLogs()`.

None of this was built or run, because there is no Xcode in this environment.

## Notes for the reviewer

- The Xcode MCP tools that the `xcode-file-management` skill requires were not available. I registered
  the two new files in `Datadog/Datadog.xcodeproj/project.pbxproj` by hand. The new entries copy the
  existing `SynchronizedTags.swift` / `SynchronizedTagsTests.swift` entries: build file, file reference,
  `Log` group, and the same Sources phase. Please check this in Xcode.
- No public API, no networking change, no new dependency.

## Files changed

- `DatadogLogs/Sources/Log/RecentLogs.swift` (new)
- `DatadogLogs/Sources/Feature/LogsFeature.swift`
- `DatadogLogs/Sources/Logger.swift`
- `DatadogLogs/Sources/RemoteLogger.swift`
- `DatadogLogs/Tests/Log/RecentLogsTests.swift` (new)
- `DatadogLogs/Tests/RemoteLoggerTests.swift`
- `DatadogLogs/Tests/LoggerTests.swift`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md` (new)
