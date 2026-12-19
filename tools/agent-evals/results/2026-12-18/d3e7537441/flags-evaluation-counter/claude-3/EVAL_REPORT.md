# EVAL_REPORT

## Summary

Added per-flag evaluation counting to DatadogFlags, so that a later PR can report the counts as telemetry.

- New internal `FlagEvaluationCounter` (`DatadogFlags/Sources/Client/FlagEvaluationCounter.swift`):
  - `recordEvaluation(for flagKey:)` adds one to the count of the given key.
  - `takeCounts() -> [String: Int]` returns the counts and resets them in one call. Both happen inside one `@ReadWriteLock` `mutate`. So an evaluation recorded at the same time goes into exactly one result: this call's or the next one's.
  - It uses the same lock (`@ReadWriteLock`) as `EvaluationAggregator` and the other Flags types.
- `FlagsClient`:
  - Has a new `internal let evaluationCounter`, passed through the internal init. The parameter defaults to `FlagEvaluationCounter()`, so existing call sites don't change.
  - `evaluate(key:defaultValue:)` records the key first. This counts every typed `get*Value`/`get*Details` call and the `getDetailsWithExposure` SPI, including evaluations that return the default value because of an error.
  - The `send*` SPI methods are not counted, because they report evaluations the caller already made and don't evaluate anything.

## Tests

- `FlagEvaluationCounterTests`:
  - an empty counter returns no counts
  - counts are kept per key
  - `takeCounts()` resets the counts
  - recording from many threads at once (`callConcurrently`, 10 keys × 100 iterations) loses no evaluations
  - recording and `takeCounts()` running at the same time: the sum of all results equals the total recorded, so nothing is lost or counted twice
- `FlagsClientTests`:
  - evaluations are counted per key on the success, type-mismatch, flag-not-found, and `getDetailsWithExposure` paths
  - evaluations are counted when the provider is not ready
  - concurrent evaluations through the client are all counted. This test uses NOP loggers because the logger mocks are not thread-safe.

I could not build or run anything here (no Xcode), so none of these changes has been compiled or tested.

## Things for the reviewer

- **Project file edited by hand.** The project's Xcode file-management skill says to use the Xcode MCP tools, which this environment doesn't have. I added the two new files to `Datadog/Datadog.xcodeproj/project.pbxproj` by copying the entries for `EvaluationAggregator.swift` and `EvaluationAggregatorTests.swift`: same groups and build phases, new unique IDs. Please check that Xcode opens the project cleanly.
- **One counter per client.** Each `FlagsClient` gets its own counter, created in `doCreate` through the default argument. If the telemetry PR needs one set of counts across all clients, it can pass a shared instance, for example one owned by `FlagsFeature`.
- **No limit on stored keys.** The counter stores every distinct key it sees. Flag keys are a finite, server-defined set, but a caller that passes arbitrary keys could make the dictionary grow until the next `takeCounts()`. The telemetry PR may want a cap.

## Files changed

- `DatadogFlags/Sources/Client/FlagEvaluationCounter.swift` (new)
- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Tests/Client/FlagEvaluationCounterTests.swift` (new)
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md` (new)
