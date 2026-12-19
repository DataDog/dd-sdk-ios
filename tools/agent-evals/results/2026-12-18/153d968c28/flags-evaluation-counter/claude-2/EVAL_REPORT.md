# Per-flag evaluation counting in DatadogFlags

## Summary

- Added the internal `FlagEvaluationCounter`. `recordEvaluation(for:)` adds one to a flag key's count. `resetCounts()` returns the counts and clears them in a single `@ReadWriteLock` `mutate`, so each evaluation is returned by exactly one call, even when records and resets run at the same time.
- The counter keeps at most 1,000 distinct keys between resets (the same cap as `EvaluationAggregator`), so dynamic flag keys cannot grow memory without limit. Keys already counted keep counting. Evaluations of new keys past the cap are not counted until the next reset.
- `FlagsFeature` owns one counter that all clients share, so the later telemetry PR can read it from the feature. `FlagsClient` takes the counter through its internal init. The parameter defaults to a new counter, so existing test call sites do not change.
- `FlagsClient.evaluate` records each evaluation first, before any other work. This covers every public `get*Value` / `get*Details` call and the SPI `getDetailsWithExposure`, whatever the result (success, error, flag not found, type mismatch). It is not affected by `trackEvaluations` or the `dd_evaluation_telemetry_opt_out` setting, because the docs say those control customer-facing evaluation reporting, not SDK internal telemetry. `sendFlagEvaluation*` (React Native SPI) does not count, because it reports an evaluation done elsewhere rather than performing one.
- Tests cover: no counts; counting per key; reset clears the counts; empty key; the key cap; recording from many threads at the same time (`concurrentPerform`); resetting while many threads record, where the sum of all resets equals the number of records; and client-level counting across result types, through the SPI path, with evaluation reporting disabled, and shared across two clients of one feature.

## Not verified / notes for the reviewer

- Nothing was built or run (no Xcode in this environment).
- The Xcode MCP was not available, so I edited `project.pbxproj` by hand. I added the four entries for each new file (build file, file reference, group, Sources phase) next to the matching `EvaluationAggregator` entries, with new unique IDs. Please check that Xcode opens the project cleanly.
- For the follow-up telemetry PR: flag keys are names that customers choose. Decide whether they can be sent in internal telemetry as-is, or need hashing or allow-listing. A flag key can be customer data.

## Files changed

- `DatadogFlags/Sources/Client/FlagEvaluationCounter.swift` (new)
- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Sources/Feature/FlagsFeature.swift`
- `DatadogFlags/Tests/Client/FlagEvaluationCounterTests.swift` (new)
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md` (new)
