In DatadogFlags, add per-flag evaluation counting, so that a later PR can report it as telemetry.

`FlagsClient` evaluations can run on any thread, and several can run at the same time. Add an internal type that records how many times each flag key was evaluated, and that can return the current counts and reset them in one call. Call it from the evaluation path in `FlagsClient`. Add unit tests, including one that records from many threads at the same time.
