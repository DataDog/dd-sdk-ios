# Per-flag evaluation counting in DatadogFlags

## Summary
- Added the internal `FlagEvaluationCounter`. It keeps a `[String: Int]` of flag key → evaluation count, guarded by `@ReadWriteLock`.
  - `recordEvaluation(for:)` adds one to the count for a key.
  - `takeCounts()` returns the current counts and resets them inside one write lock, so an evaluation recorded at the same time is counted exactly once: in this call or the next, never lost and never duplicated.
- `FlagsFeature` owns one counter (`evaluationCounter`), and `FlagsClient.doCreate` passes it to every client. The later telemetry PR can read the SDK-wide counts from the feature.
- `FlagsClient.evaluate(key:defaultValue:)` records the key first, before any other work. It runs for every `get*Value`, `get*Details`, and `getDetailsWithExposure` call, whatever the result (success, error, or not ready). It also runs when `trackEvaluations`, `trackExposures`, or the subject telemetry opt-out are off, because those settings only control customer-facing evaluation reporting, not SDK internal telemetry (see the `Configuration` docs).
- The new `FlagsClient.init` parameter `evaluationCounter` has a default value, so existing callers and tests do not change. No public API changed.

## Tests
- `FlagEvaluationCounterTests`: starts empty, counts per key, taking resets, many threads recording at once (`concurrentPerform`, 16 threads), and taking counts while 16 threads record (the sum of all snapshots equals the total recorded).
- `FlagsClientTests`: counts across all evaluation outcomes, counts with reporting turned off, clients created through `FlagsClient.create` share the feature's counter, and many threads evaluating at once through one client.

Nothing was built or run, because Xcode is not available here.

## Points for the reviewer / the telemetry PR
- Flag keys are recorded as passed in, and there is no limit on the number of distinct keys. If a caller makes up keys dynamically, the dictionary grows until `takeCounts()` is called. The telemetry PR should take counts regularly, and may want a limit on keys. It should also decide whether raw flag keys may go into telemetry (obfuscated configurations hide keys from the network).
- The Xcode MCP server was not available, so I added the two new files to `Datadog/Datadog.xcodeproj/project.pbxproj` by hand. I copied the entries for `ExposureTracker.swift` and `ExposureTrackerTests.swift`, which belong to one target each, and used new unique IDs. Please check this in Xcode.

## Files changed
- `DatadogFlags/Sources/Client/FlagEvaluationCounter.swift` (new)
- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Sources/Feature/FlagsFeature.swift`
- `DatadogFlags/Tests/Client/FlagEvaluationCounterTests.swift` (new)
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md`
