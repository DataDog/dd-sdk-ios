# Per-flag evaluation counting in DatadogFlags

## Summary

- Added `FlagEvaluationCounter`, an internal type. It stores a `[String: Int]` of counts per flag key behind `@ReadWriteLock`.
  - `recordEvaluation(for:)` adds one to a key's count.
  - `takeCounts()` returns the current counts and resets them, all under one write lock. Each evaluation is therefore returned by exactly one call, even while other threads are recording.
- `FlagsFeature` owns one counter (`evaluationCounter`) that all clients share, so the follow-up telemetry PR can read it from the feature.
- `FlagsClient` takes the counter in its internal initializer. The parameter defaults to a new counter, so existing call sites and tests do not change. `doCreate` passes the feature's counter.
- `FlagsClient.evaluate` records the key first. Every evaluation is counted:
  - all public `get*Value` / `get*Details` calls, and `getDetailsWithExposure` (the React Native SDK path);
  - failed evaluations (not ready, flag not found, type mismatch, invalid context, parse error);
  - evaluations when `trackEvaluations` / `trackExposures` are off, or the subject opted out of evaluation telemetry. Those settings cover customer-facing evaluation reporting. The docs say they must not disable SDK diagnostics.
- `FallbackFlagsClient` (no-op mode) counts nothing.

## Tests

All added as `FlagEvaluationCounterTests` in `FlagsClientTests.swift`:
- empty counts; counting per key; `takeCounts()` resets;
- concurrent recording from many threads (10 keys × 1,000 records, all counted);
- concurrent recording with `takeCounts()` calls in between (summed takes equal the total recorded);
- client counting: successful and failed evaluations, before flags load, with reporting disabled, concurrent evaluations through a client;
- clients created through the feature share its counter.

I could not build or run these tests here (no Xcode).

## Notes for the reviewer / follow-up PR

- **File placement:** I added no new files. Registering them in `Datadog.xcodeproj` needs the Xcode MCP tools (see the `xcode-file-management` skill), which are not available here, and the project rules forbid editing `.pbxproj` by hand. So the type is at the end of `FlagsClient.swift`, and its tests are a separate test class in `FlagsClientTests.swift`. That file already has several test classes. Moving both to their own files (`FlagEvaluationCounter.swift`, `FlagEvaluationCounterTests.swift`) with the Xcode MCP tools is a small change.
- **No size limit:** the dictionary has no cap on the number of keys. Its size is limited by how many distinct keys the app evaluates, and it shrinks when the reporter calls `takeCounts()`. Add a cap in the reporting PR if keys can be unbounded.
- **Flag keys in telemetry:** the counts use raw flag keys. Before sending them as internal telemetry, the follow-up PR should decide whether raw keys are acceptable or need hashing or obfuscation (compare `FlagKeyObfuscation`).
- **Not counted:** the `@_spi(Internal)` `sendFlagEvaluation*` methods are not counted. They report evaluations that a wrapper SDK already made. If the wrapper evaluated through `getDetailsWithExposure`, that evaluation is already counted. I did not confirm how the React Native SDK evaluates; if it evaluates from `getFlagAssignments()` on its own side, the follow-up PR may need to count in `sendFlagEvaluation` too.

## Files changed

- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Sources/Feature/FlagsFeature.swift`
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `EVAL_REPORT.md`
