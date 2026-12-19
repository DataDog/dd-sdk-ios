# Evaluation report

Added an internal `FlagsEvaluationCounter` owned by each `FlagsClient`. It uses the existing `@ReadWriteLock` helper to count evaluations by flag key and atomically return and reset all counts with `collectAndReset()`.

The shared native evaluation path records each attempt once, including failed evaluations and the exposure-aware getter. Internal counts are independent of customer-facing evaluation reporting settings. Reading assignment snapshots does not increment counts. Telemetry reporting is left for the later PR.

Added unit tests for per-key counts, empty collections, reset behavior, snapshot independence, 10,000 concurrent recordings, and concurrent recording and collection without lost or duplicate counts. Client coverage checks typed and generic getters, error paths, separate clients, reporting settings, and snapshot reads. The existing concurrent client evaluation test now also checks exact per-key counts.

Validation: reviewed the source, test dependencies, locking semantics, and repository-wide usages statically. No builds or tests were attempted because this environment has no Xcode, as instructed. No network or git commands were used. Swift changes stay in existing files, preserving their Xcode target membership.

Files changed:

- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `EVAL_REPORT.md`
