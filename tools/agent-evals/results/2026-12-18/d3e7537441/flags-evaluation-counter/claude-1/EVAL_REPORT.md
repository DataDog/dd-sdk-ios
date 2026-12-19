# Per-flag evaluation counting in DatadogFlags

## Summary

- New internal `FlagEvaluationCounter` (`DatadogFlags/Sources/Client/FlagEvaluationCounter.swift`).
  - `recordEvaluation(for:)` adds 1 for a flag key. `drain()` returns `[FlagEvaluationCount]` and resets the counts in one call.
  - Thread safety: the counts are in a `@ReadWriteLock` dictionary, the same pattern as `EvaluationAggregator`. Both recording and draining run inside a single `mutate`, so an evaluation that happens during a drain is counted once, either in that drain or in the next.
  - Keys are compared by their UTF-8 bytes, as `EvaluationAggregator` does. This keeps canonically equivalent flag keys (for example `café` in its two Unicode forms) as separate entries. For that reason `drain()` returns an array, not a `[String: Int]`, which would merge them again.
  - At most `maxFlagKeys` (default 1 000) distinct keys are counted between two drains. Keys already being counted keep counting, but new keys are ignored until the next drain. Nothing drains the counter yet, so without this limit, apps that use dynamic flag keys would use more and more memory.
- `FlagsFeature` owns one counter (`evaluationCounter`) shared by all clients. `FlagsClient.doCreate` passes it to each client.
- `FlagsClient` has a new init parameter, `evaluationCounter`, which defaults to a new counter so existing call sites don't change. The first line of `evaluate(key:defaultValue:)` records the evaluation. That path covers every `get*Value` / `get*Details` call and the React Native `getDetailsWithExposure`.
  - Every evaluation is counted, whatever its outcome (including errors and defaults) and whatever the evaluation-reporting settings (`trackEvaluations`, the telemetry opt-out attribute). Those settings cover customer-facing evaluation reporting, not SDK internal telemetry. The `Configuration` doc comment says this explicitly.
  - Not counted: `FlagsClientInternal.sendFlagEvaluation*` and `sendFlagRUMEvaluation`. These are React Native calls that report an evaluation the bridge already made through `getDetailsWithExposure` or did itself on cached assignments. Counting them would risk counting the same evaluation twice. The later telemetry PR should check this choice.

## Tests

- `FlagEvaluationCounterTests`:
  - an empty drain
  - counts per key
  - drain resets the counts
  - canonically equivalent keys stay separate
  - the key limit
  - recording from many threads at once (`DispatchQueue.concurrentPerform`, 10 keys × 1 000)
  - draining while other threads record, checking that no evaluation is lost
- `FlagsClientTests`:
  - counting through the client for error and default outcomes, including `getDetailsWithExposure`
  - counting with `trackEvaluations: false`
  - two clients created through `FlagsClient.create` share the feature's counter

Nothing was built or run (no Xcode in this environment).

## Needs follow-up before merge

- **Xcode project registration:** the Xcode MCP server isn't available here, and the repo skill forbids editing `.pbxproj` by hand. So the two new files are **not yet added to `Datadog/Datadog.xcodeproj`**. SwiftPM picks them up on its own, but the Xcode build won't compile until they are added (`DatadogFlags` and `DatadogFlagsTests` targets) using the `xcode-file-management` skill.
- The 1 000-key limit is my own choice. Adjust it if the planned telemetry has a different budget.

## Files changed

- `DatadogFlags/Sources/Client/FlagEvaluationCounter.swift` (new)
- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Sources/Feature/FlagsFeature.swift`
- `DatadogFlags/Tests/Client/FlagEvaluationCounterTests.swift` (new)
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `EVAL_REPORT.md` (new)
