# Evaluation counting

Added an internal `FlagEvaluationCounter` owned by each `FlagsClient`. It records every native evaluation by flag key, including errors and evaluations with customer-facing reporting disabled. Recording and `collectAndReset()` use the same `ReadWriteLock`, so collecting counts and resetting them is atomic with respect to concurrent evaluations. Telemetry reporting is left for the later PR.

Added unit coverage for empty counts, per-key totals, reset intervals, snapshot independence, concurrent recording, and concurrent recording with collection. Extended client coverage for typed getters, errors, opt-out, disabled reporting, independent clients, and concurrent evaluations.

The new type and tests reside in existing Swift files to preserve Xcode target membership without requiring Xcode file registration. Reviewed the evaluation call paths and changes statically. No builds or tests were attempted because Xcode is unavailable, as instructed. No network or git commands were used.

Files changed:

- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `EVAL_REPORT.md`
