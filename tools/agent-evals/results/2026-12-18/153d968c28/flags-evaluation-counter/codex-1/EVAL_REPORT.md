# Evaluation counting

Added an internal `FlagsEvaluationCounter` per `FlagsClient`. It uses the existing `@ReadWriteLock` helper for atomic increments and a combined snapshot/reset. The shared evaluation path records each call once, including default/error results, independently of customer-facing evaluation reporting. Telemetry emission is deferred to a later PR.

Added unit coverage for per-flag counts, empty and repeated snapshots, reset and instance isolation, all getters, error paths, reporting opt-out, concurrent recording, and concurrent recording with resets. Registered the new source and test files in the Xcode project.

Validation: reviewed synchronization, call sites, and project references statically. Builds and tests were not attempted because this environment has no Xcode, as instructed. No network or git commands were used.

Files changed:

- `DatadogFlags/Sources/Client/FlagsEvaluationCounter.swift` (new)
- `DatadogFlags/Sources/Client/FlagsClient.swift`
- `DatadogFlags/Tests/Client/FlagsEvaluationCounterTests.swift` (new)
- `DatadogFlags/Tests/Client/FlagsClientTests.swift`
- `Datadog/Datadog.xcodeproj/project.pbxproj`
- `EVAL_REPORT.md` (new)
