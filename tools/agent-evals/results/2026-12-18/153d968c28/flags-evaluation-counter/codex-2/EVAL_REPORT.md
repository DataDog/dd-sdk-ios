# Evaluation Report

Added an internal `FlagEvaluationCounter` using the existing `@ReadWriteLock` helper. Increments and collection/reset each hold an exclusive lock, so concurrent evaluations cannot be lost or counted twice across collections.

Each `FlagsClient` owns a counter and records at the shared evaluation entry point, including evaluations that return defaults. Counts are available internally for a later telemetry PR; this change does not emit telemetry.

Added unit coverage for per-key counts, empty collections, reset and snapshot independence, concurrent recording, collection racing with recording, typed client getters, default-return paths, client isolation, and concurrent client evaluations. Registered both new Swift files in their Xcode targets.

Validation was limited to static review, repository-wide usage searches, and local checks of project references, target membership, and whitespace. Builds and tests were not attempted, as instructed. No network or git commands were used.

Changed files:

- `DatadogFlags/Sources/Client/FlagEvaluationCounter.swift` (new)
- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Tests/Client/FlagEvaluationCounterTests.swift` (new)
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md` (new)
