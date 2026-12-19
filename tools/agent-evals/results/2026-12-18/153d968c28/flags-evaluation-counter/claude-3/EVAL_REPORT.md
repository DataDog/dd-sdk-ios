# Per-flag evaluation counting in DatadogFlags

## Summary

- Added `FlagEvaluationCounter`, an internal type that counts evaluations per flag key.
  - `record(flagKey:)` adds one evaluation.
  - `drainCounts()` returns the current counts and resets them in one call.
  - The counts are stored behind `@ReadWriteLock`. Reading and resetting happen inside a single `mutate`, so an evaluation recorded at the same time is never lost and never counted twice.
- `FlagsFeature` owns one `evaluationCounter`, and every `FlagsClient` it creates uses it (`doCreate` passes `feature.evaluationCounter`). The later telemetry PR can therefore read all counts from the feature in one place.
- `FlagsClient.evaluate(key:defaultValue:)` records the key at the start of each evaluation. This covers every public `get*Value` / `get*Details` call and `getDetailsWithExposure`, including evaluations that return an error (not ready, flag not found, type mismatch, and so on).
- The count is kept for SDK internal telemetry, so per-client `trackEvaluations: false` and the per-subject `dd_evaluation_telemetry_opt_out` do not affect it. The public docs for these settings say they do not control SDK internal telemetry.
- `FlagsClient.init` gets a new `evaluationCounter` parameter with a default value, so the existing call sites in tests did not need to change.

## Decisions the reviewer may want to revisit

- The React Native SPI methods (`sendFlagEvaluation`, `sendFlagEvaluationEvent`, …) are **not** counted. Those evaluations happen in JS, and counting them here as well could count some evaluations twice. If RN evaluations should be included, add a `record` call in `sendFlagEvaluation`.
- There is no limit on the number of distinct keys. Memory grows with the number of distinct flag keys evaluated (not with the number of evaluations) until `drainCounts()` is called. The reporting PR should drain on a regular schedule. A key limit could be added if needed.
- The new files were added to `project.pbxproj` by hand, copying the existing `EvaluationAggregator` entries. The Xcode MCP was not available. Please check that Xcode opens the project cleanly.
- I could not build or run anything here (no Xcode), so none of the code or tests have been compiled or run.

## Files changed

- `DatadogFlags/Sources/Client/FlagEvaluationCounter.swift` (new)
- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Sources/Feature/FlagsFeature.swift`
- `DatadogFlags/Tests/Client/FlagEvaluationCounterTests.swift` (new; includes concurrent record tests and a concurrent record+drain test)
- `DatadogFlags/Tests/Client/FlagsClientTests.swift` (client counting, not-ready path, subject opt-out, shared counter across clients)
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md`
