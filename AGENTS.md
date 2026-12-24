# AI Agents Guide for dd-sdk-ios

> This file is a **map**, not an encyclopedia. It provides the entry point and pointers to deeper documentation. Start here, then follow the links relevant to your task.

## SDK Philosophy

The SDK powers mission-critical telemetry for thousands of customer apps. All changes must preserve stability, compatibility, and performance. See `ZEN.md` for the full philosophy:

1. **Zero crashes caused by SDK code** — prefer making the SDK non-operational over throwing exceptions
2. **Small footprint** — minimize runtime performance impact, library size, and network load
3. **Stability** — avoid breaking changes; minor updates must be transparent
4. **Compatibility** — support iOS 15.0+ and macOS 12.0+, both Swift and Objective-C

## Documentation Map

```
AGENTS.md                ← You are here (entry point)
ZEN.md                   ← SDK philosophy and principles
CONTRIBUTING.md          ← General contribution guidelines

docs/
├── ARCHITECTURE.md      ← Module structure, data flow, key abstractions, protocols,
│                          thread safety, HTTP upload, dependencies
├── CONVENTIONS.md       ← Naming, SwiftLint rules, conditional compilation,
│                          generated models, file headers, commit/PR format
├── ERROR_HANDLING.md    ← Customer-facing error safety + internal telemetry
│                          error reporting (TelemetrySanitizableError)
├── DEVELOPMENT.md       ← Recipes for adding features/commands/providers,
│                          RFC process, build & test quick reference
├── TESTING.md           ← Test conventions, mock infrastructure (.mockAny(),
│                          .mockRandom(), .mockWith()), DatadogCoreProxy usage
├── KNOWN_CONCERNS.md    ← Fragile areas requiring extra caution
├── SWIZZLING.md         ← Mandatory swizzling patterns and real incidents
├── LLM_FEATURE_DOCS_GUIDELINES.md  ← How to update *_FEATURE.md files
├── sdk_performance.md              ← SDK performance benchmarks
└── session_replay_performance.md   ← Session Replay performance benchmarks

Feature-specific docs (in each module directory):
├── DatadogRUM/RUM_FEATURE.md
├── DatadogSessionReplay/SESSION_REPLAY_FEATURE.md
├── DatadogTrace/TRACE_FEATURE.md
├── DatadogProfiling/PROFILING_FEATURE.md
├── DatadogLogs/LOGS_FEATURE.md
├── DatadogFlags/FLAGS_FEATURE.md
├── DatadogCrashReporting/CRASH_REPORTING_FEATURE.md
├── DatadogCore/CORE_FEATURE.md
└── DatadogWebViewTracking/WEBVIEW_TRACKING_FEATURE.md
```

## Where to Look First

| Task | Start with |
|------|-----------|
| Understand module boundaries & data flow | `docs/ARCHITECTURE.md` |
| Add a new feature, command, or provider | `docs/DEVELOPMENT.md` |
| Write or fix tests | `docs/TESTING.md` |
| Check naming, lint, commit format | `docs/CONVENTIONS.md` |
| Touch swizzling code | `docs/SWIZZLING.md` |
| Report an error to internal telemetry | `docs/ERROR_HANDLING.md` |
| Modify a fragile area | `docs/KNOWN_CONCERNS.md` |
| Work on RUM specifically | `DatadogRUM/RUM_FEATURE.md` |
| Work on Session Replay specifically | `DatadogSessionReplay/SESSION_REPLAY_FEATURE.md` |
| Work on Trace (APM) specifically | `DatadogTrace/TRACE_FEATURE.md` |
| Work on Profiling specifically | `DatadogProfiling/PROFILING_FEATURE.md` |
| Work on Logs specifically | `DatadogLogs/LOGS_FEATURE.md` |
| Work on Feature Flags specifically | `DatadogFlags/FLAGS_FEATURE.md` |
| Work on Crash Reporting specifically | `DatadogCrashReporting/CRASH_REPORTING_FEATURE.md` |
| Work on Core (initialization, consent, batching, upload) specifically | `DatadogCore/CORE_FEATURE.md` |
| Work on WebView Tracking specifically | `DatadogWebViewTracking/WEBVIEW_TRACKING_FEATURE.md` |
| Update a `*_FEATURE.md` file | `docs/LLM_FEATURE_DOCS_GUIDELINES.md` |

## Critical Rules (always apply)

- **Read `docs/ARCHITECTURE.md` and `docs/CONVENTIONS.md` before you write code.** Their thread-safety, naming and lint rules apply to every module. `CLAUDE.md` imports both files; other agents must open them.
- **When nearby code and `docs/` disagree, follow `docs/`.** Some module code is older than the current rules (for example `NSLock` outside the swizzling code). Do not copy a pattern only because a file near your change uses it.
- **Look for an existing helper before you add one.** Before you add a lock, queue, property wrapper, extension or utility, search `DatadogInternal/Sources` for one that does the same job and use it. For shared mutable state, that is `@ReadWriteLock`.
- **Never crash customer apps.** Use NOP implementations when the SDK is not initialized.
- **Feature modules must not import each other.** Only `DatadogCore` orchestrates.
- **Always search for usages across the entire codebase** before considering a change complete — update call sites in `DatadogCore`, `DatadogInternal`, encoders, ObjC bridges, and `.pbxproj`.
- **Do NOT modify generated files** (RUM and Session Replay models in `DatadogInternal/Sources/Models/`).
- **Do NOT add new dependencies** without explicit approval.
- **Do NOT change networking formats or endpoints.**
- **Do NOT introduce new public API** without RFC review.
- **Do NOT edit build scripts** unless instructed.
- **Do NOT name branches with `codex`.** Use repo branch naming conventions instead.
- **Never mention AI assistant names** (Claude, ChatGPT, Cursor, Copilot, etc.) in commit messages, PR descriptions, code comments, or co-author tags.
- **Never write or modify a swizzle without reading `docs/SWIZZLING.md` first.** Past incidents have caused production crashes.
- **Never report a raw `Error` to internal telemetry.** `"\(error)"` can embed customer data (e.g. `EncodingError.invalidValue` embeds the offending value). Always go through `Telemetry.error(_:)`, which sanitizes via `TelemetrySanitizableError`; see `docs/ERROR_HANDLING.md`. Past incidents have leaked customer PII and auth tokens this way.

## Quick Reference

| Task | Command |
|------|---------|
| Setup | `make` |
| Lint | `./tools/lint/run-linter.sh` |
| Test iOS | `make test-ios SCHEME="<scheme>"` |
| All iOS tests | `make test-ios-all` |
| Test watchOS | `make test-watchos SCHEME="<scheme>"` |
| Test visionOS | `make test-visionos SCHEME="<scheme>"` |
| Build SPM | `make spm-build-ios` |
| API surface | `make api-surface` |

Full command reference: `docs/DEVELOPMENT.md`
