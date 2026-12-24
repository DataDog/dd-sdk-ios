In DatadogLogs, keep the last 50 log messages in memory, so that a later PR can attach them to crash reports.

Loggers can be called from any thread, and several can log at the same time. Add an internal type that stores the most recent 50 messages (message text, level and date), and that can return a copy of them in order. Record each message that a `Logger` sends. Add unit tests, including one that logs from many threads at the same time.
