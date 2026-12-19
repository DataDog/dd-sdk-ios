# EVAL_REPORT

## Summary

Added an in-memory buffer of the 50 most recent log messages in `DatadogLogs`, for a later PR to attach to crash reports.

- **`RecentLogMessages`** (internal, `Sendable`): a fixed-capacity ring buffer (default 50) protected by the SDK's `ReadWriteLock`, like `SynchronizedTags`/`SynchronizedAttributes`. `record(_:)` adds a `RecentLogMessage` (`message`, `level`, `date`) and drops the oldest one when full. `messages()` returns a copy ordered oldest → newest. A capacity `<= 0` keeps nothing; it never crashes.
- **Ownership:** `LogsFeature` owns one instance (`recentMessages`), so every logger created from the same core shares it. The crash-reporting PR can read it from the feature.
- **Recording:** `RemoteLogger.internalLog` records each message. Every path goes through it: the public `log`/`debug`…`critical` methods, `_internal.log`, and `_internal.critical`. It records on the calling thread, using the same `date` as the log event. `RemoteLogger.init` takes a new `recentMessages:` parameter, which `Logger.create` passes from the feature.

## Decisions to review

1. **Meaning of "a message that a `Logger` sends".** I record a message only once it passes the logger's sampler and `remoteLogThreshold`, which is the point where it is sent to Datadog. As a result:
   - Messages a logger drops because of sampling or threshold are **not** recorded.
   - Loggers that only print to the console (`remoteSampleRate: 0` with `consoleLogFormat`) record nothing, because they send nothing.
   - The message is recorded **before** the user's `eventMapper` runs. That runs asynchronously, so a message the mapper later drops or changes still appears with its original text.
   If crash reports should show everything the app logged, move the `record` call above the `sampler`/`threshold` guards in `RemoteLogger.internalLog`. It is a one-line move.
2. **Cross-thread ordering** follows the order in which threads take the lock. Within one thread, messages keep the order they were logged in. Across threads, the order matches the order of `record` calls, not strictly the `date` values.
3. **pbxproj edited by hand.** The `xcode-file-management` skill requires the Xcode MCP tools, which this environment doesn't have. I created the two new files directly and added entries to `Datadog/Datadog.xcodeproj/project.pbxproj` that copy the existing `SynchronizedTags.swift` / `SynchronizedTagsTests.swift` entries (file ref, build file, group, Sources phase). The object IDs are placeholder-style (`A1B2C3D4E5F60718293040xx`). They are unique, but you may want to regenerate them by re-adding the files through Xcode. SPM and the podspecs pick the files up by glob.

**Not built or run:** there is no Xcode in this environment, so nothing has been compiled or tested.

## Tests

- `RecentLogMessagesTests` (new): default capacity of 50; empty buffer; below, at and above capacity; keeps the last 50 of 123 in order; returned array is a copy; zero or negative capacity. Two concurrency tests:
  - 8 threads each log 1,000 messages at once while also reading. The test checks that 50 messages remain, that each thread's messages stay in order, and that the newest message is the last one logged by some thread.
  - A `callConcurrently` stress test that mixes `record`, `messages()` and `capacity`.
- `RemoteLoggerTests`: messages are recorded with the right text, level and date through the public and `_internal` APIs. Messages below the threshold or rejected by the sampler are not recorded.
- `LoggerTests`: two loggers created with `Logger.create` write to the same feature-level buffer.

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
