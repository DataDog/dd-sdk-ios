# EVAL_REPORT

## Summary

DatadogLogs now keeps the 50 most recent log messages in memory, so a later PR can attach them to crash reports. Nothing reads them yet, and nothing is uploaded.

- **`RecentLogMessages`** (new, internal): a fixed-size ring buffer of `RecentLogMessage` (`message`, `level`, `date`). `ReadWriteLock` (from `DatadogInternal`) protects it. `record(_:)` takes the write lock once per message and does O(1) work. `messages()` returns a copy ordered from oldest to newest. The default capacity is 50.
- **`LogsFeature`** owns one `RecentLogMessages` instance, so every logger created from the same core shares it.
- **`RemoteLogger`** gets it through its `init` (from `Logger.create` → `feature.recentLogMessages`). It records each message on the caller's thread **after** the sampling and threshold checks, which means it records the logs that the logger actually sends. It uses the same `date` as the log event. Messages sent through `InternalLoggerProtocol` (cross-platform `log(...)` and `critical(...)`) are recorded too, because they go through `internalLog`.

## Choices a reviewer should check

1. **Recorded before `LogEventMapper`.** The stored text is what the app passed in, before the user's event mapper scrubs or drops anything. I recorded on the caller's thread so that the buffer is up to date the moment `log` returns, which matters for crash breadcrumbs. The mapper may run asynchronously, so recording after it could miss the last messages before a crash. The catch is that the follow-up PR that attaches these messages to crash reports must decide whether data the mapper scrubbed or dropped can show up there. If it can't, the recording has to move into the `createLogEvent` callback in `RemoteLogger` and use `log.message`.
2. **Logs that are only printed to the console are not recorded.** Neither are sampled-out logs or logs below the remote threshold. "Messages a Logger sends" here means sent to Datadog.
3. **Message text is not truncated.** Memory use is 50 × the message size. If very large messages are a concern, the follow-up could cap the text length.
4. **Order:** messages are kept in the order `record` acquired the lock. When several threads log at once, each thread's messages stay in order, but `date`s from different threads can be slightly out of order.

## Verification

Nothing was built or run: there is no Xcode in this environment. The Xcode MCP tools were not available either, so I added the two new files to `Datadog/Datadog.xcodeproj/project.pbxproj` by hand, copying the `SynchronizedTags` entries: file reference, `Log` group, and `DatadogLogs` / `DatadogLogsTests` Sources build phases. Please open the project in Xcode to confirm these entries are correct.

## Tests added

- `RecentLogMessagesTests`: empty buffer, stored fields, order, exact capacity, dropping the oldest messages (custom capacity and the default 50), returned arrays are copies, zero and negative capacity, and a concurrency test. In that test 8 threads each write 1,000 messages while 8 reader threads take copies. It checks the count is 50, there are no duplicates, every thread's messages are in order in every copy, and the newest message is the last message of some thread.
- `RemoteLoggerTests`: records text, level and date; skips logs below the threshold or sampled out; records internal and cross-platform logs; and a test where 4 loggers share one buffer and log from 16 threads at the same time.
- `LoggerTests`: two loggers created from the same core share the feature's buffer.

## Files changed

- `DatadogLogs/Sources/Log/RecentLogMessages.swift` (new)
- `DatadogLogs/Sources/Feature/LogsFeature.swift`
- `DatadogLogs/Sources/RemoteLogger.swift`
- `DatadogLogs/Sources/Logger.swift`
- `DatadogLogs/Tests/Log/RecentLogMessagesTests.swift` (new)
- `DatadogLogs/Tests/RemoteLoggerTests.swift` (new `recentLogMessages:` argument at the 21 existing call sites, plus new tests)
- `DatadogLogs/Tests/LoggerTests.swift`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md` (new)
