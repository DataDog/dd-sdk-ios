---
name: dd-sdk-ios:verify-telemetry
description: Use when adding or changing SDK internal telemetry (configuration, usage, metrics, debug/error) from any module — verify it end to end before opening the PR, in addition to unit tests — or to check what telemetry an SDK feature currently sends. Runs the Example app on a simulator, pulls the telemetry back from Datadog with the Datadog MCP, and helps troubleshoot when nothing shows up.
---

# Verifying SDK Telemetry End to End

## Overview

Unit tests prove the SDK builds the right telemetry payload; this proves it **arrives and reads correctly in Datadog**. Do it whenever a change adds or modifies telemetry, and any time you need to see what telemetry a feature really sends.

Build the working tree into the `Example` app, run it on a simulator with telemetry sampling forced to 100%, then query the telemetry with a Datadog MCP.

Two ways to use it, same procedure:

- **New or changed telemetry**: derive the expected payload from the code you changed, then compare it with what arrived (step 4).
- **Existing telemetry** (investigating, or checking a feature has no regression): skip the comparison and just inspect what arrived.

Facts that shape the procedure:

- Telemetry comes from **many modules**, not only RUM and Session Replay: Core (upload and storage metrics, configuration), Logs, Trace, CrashReporting, WebViewTracking, Flags, Profiling, RUM, SR. All of it goes through the core message bus to RUM's `TelemetryReceiver` and is sent via the RUM intake. **RUM must therefore be enabled** for any telemetry to be sent.
- Telemetry is **not a RUM event**: `@type:telemetry` in RUM search returns nothing. Datadog ingests it as **logs** with `service:dd-sdk-ios`, whichever org the Example app's credentials belong to.
- It is only checkable by Datadog employees: it needs a Datadog MCP connected to the org that holds those logs.
- The Example app's RUM application id is carried in the payload (`@application.id`) and is the filter to isolate your run. No extra RUM app is needed.
- Never commit, or paste in a PR, credentials, org ids or log links. Links go to the developer in the chat only.

## Prerequisites checklist

Most failures are one of these.

1. **`xcconfigs/Datadog.local.xcconfig` exists** (gitignored, created by `make repo-setup`; every contributor is expected to have it) with a real `RUM_APPLICATION_ID` and `DATADOG_CLIENT_TOKEN`. If missing, ask the user for the values — never invent them, never print or commit them. Values may carry a trailing `// comment`; the app id is the leading UUID. Check the shape without leaking it:
   ```bash
   grep -E "^(RUM_APPLICATION_ID|DATADOG_CLIENT_TOKEN)" xcconfigs/Datadog.local.xcconfig \
     | awk -F= '{v=$2; gsub(/[0-9a-f]/,"h",v); gsub(/[A-Za-z]/,"a",v); print $1": "v}'
   ```
   Print only the app id when you need it for a query:
   `grep ^RUM_APPLICATION_ID xcconfigs/Datadog.local.xcconfig | sed -E 's/^[^=]*=([0-9a-f-]{36}).*/\1/'`
2. **A Datadog MCP that can read the telemetry logs.** Several Datadog MCP servers can be connected at once (different orgs/sites); try `search_datadog_logs` with `service:dd-sdk-ios` on each until one returns results. Tools are deferred: `ToolSearch("select:mcp__<server>__search_datadog_logs")`. A server such as `plugin:datadog` failing with `ENOTFOUND` is unconfigured — use another.
3. **A worktree/checkout that builds** (`dd-sdk-ios:setting-up-worktree`) and a simulator available as run destination.
4. **Credentials match the target Datadog site**: uploads must be accepted (`202`); a `403` means a wrong client token.

## Sampling must be forced to 100%

Telemetry is sampled in layers; any one of them can silently drop the event you want.

| Layer | Default | Force to 100 |
|---|---|---|
| `RUM.Configuration.telemetrySampleRate` (public) | 20 | The Example app already passes 100 |
| **Configuration** telemetry only: `configurationTelemetrySampleRate` (internal) | 20 | `config._internal_mutation { $0.configurationTelemetrySampleRate = 100 }` |
| Per-metric / usage `sampleRate` (set where the telemetry is emitted) | varies | Temporarily raise it at the call site, or accept it and read `@effective_sample_rate` on the event |
| **Method-call** metrics only: a separate head sampler (`headSampleRate` of `Telemetry.startMethodCalled`, e.g. Session Replay's `methodCallTelemetrySamplingRate`, 0.1% by default) applied *before* the metric exists | varies | Raise the head rate at the call site; raising the metric's `sampleRate` cannot recover measurements the head sampler dropped |

`DD_DEBUG` only forces the *session/replay/trace* samplers — it does **not** affect telemetry.

## Procedure

Never modify the user's working tree for this: if it holds uncommitted work under test, copy it into a throwaway worktree (see `dd-sdk-ios:setting-up-worktree` for the build prerequisites), e.g.:

```bash
SCRATCH="$(mktemp -d)"
ORIG="$PWD"
export GIT_INDEX_FILE="$SCRATCH/verify.index"  # temporary index: the real one is not touched
git read-tree HEAD && git add -A               # staged + unstaged + untracked (not ignored) files
git diff --cached --binary HEAD > "$SCRATCH/change.patch"
unset GIT_INDEX_FILE
git worktree add --detach ../dd-sdk-ios-verify HEAD && cd ../dd-sdk-ios-verify
git apply "$SCRATCH/change.patch"
cp "$ORIG/xcconfigs/Datadog.local.xcconfig" xcconfigs/   # gitignored: not copied by the worktree or the patch
```

Check in the throwaway worktree that `git status` shows your change (otherwise you would verify the old code) and that `xcconfigs/Datadog.local.xcconfig` is present (otherwise the Example app crashes on launch reading the client token).

### 1. Prepare the Example app (temporary, never committed)

In `Datadog/Example/ExampleAppDelegate.swift`, make sure the code path that emits your telemetry runs: enable the module under test, set the configuration it needs, and force the samplers above. For configuration telemetry:

```swift
var rumConfig = RUM.Configuration(/* existing arguments */)
rumConfig._internal_mutation { $0.configurationTelemetrySampleRate = 100 }
RUM.enable(with: rumConfig)
```

### 2. Build and run

Rely on the existing skills rather than raw commands: build with `dd-sdk-ios:build-and-diagnose` (scheme `Example`) and launch the `Example` app on a simulator with `dd-sdk-ios:debug`. Let it run at least 30 s while exercising the feature (upload batches go out on a short cadence), note the start time (`date -u`), and check the console for SDK upload logs (a `202` means the intake accepted the batch).

### 3. Query the telemetry

Wait ~1 minute after the run for ingestion, then with the MCP from prerequisite 2:

```
search_datadog_logs(
  query: "service:dd-sdk-ios @application.id:<APP_ID>",
  from: "now-1h", limit: 20)
```

- **Narrow by telemetry kind**: add `@type:configuration`, `@type:usage`, `@type:error`, or `@type:log` (debug logs and `[Mobile Metric] …` metrics, filter by `message`).
- **Isolate your run**: `service` is always `dd-sdk-ios` and `version` is the **SDK** version of the tree you built, so rely on `@application.id`, a short `from` window and `@session.id`.
- **Pick the fields you need** with `extra_fields: [...]`, using bare names (no `@`). To discover the exact attribute paths of a telemetry kind, run one query with `limit: 1` and `extra_fields: ["*"]` (every row carries ~150 infra tags, so don't keep it for larger queries), then request only what you need.
- **Share the logs link.** The search result's metadata contains a `logs_explorer_url`: give it to the developer in the chat so they can inspect the logs themselves. Keep it local — never put it in a commit, PR description or any shared file, since it points to internal data. If it is missing, build `https://app.datadoghq.com/logs?query=<url-encoded query>` (adapt the host to the MCP's site).

### 4. Compare expected vs. actual (new or changed telemetry)

Derive the expected values from the **code in the tree you built** (defaults can change), then diff against the event. Report both as exact values, in a table:

| Field | Expected (from the code) | Actual (from the log) |
|---|---|---|

Also check that the event arrives once, with the right `@type`, and that `@effective_sample_rate` is what you forced.

### 5. Cleanup

Stop the app, remove the throwaway worktree if you created one (`git worktree remove <worktree>`). Nothing from this procedure is committed: harness edits and `Datadog.local.xcconfig` stay local.

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| App crashes on launch reading the client token / application id | `Datadog.local.xcconfig` missing or empty — prerequisite 1; clean build folder after editing it |
| Uploads not `202` (e.g. `403`) | Wrong or revoked client token, or the site doesn't match the token's org |
| No telemetry logs at all | MCP not connected to the org holding the telemetry (prerequisite 2); RUM not enabled; sampling not forced (see table); run too short; filtering on `service:<custom>` instead of `@application.id` |
| A field/attribute query returns nothing | Wrong attribute path: discover the real one with a `limit: 1`, `extra_fields: ["*"]` query. Top-level attributes are queried as `@<name>`; nested ones as `@<parent>.<name>` |
| Telemetry present but the new field is missing/old | Built the wrong tree (check `version`, rebuild from the right worktree, reinstall the app) |
| `@type:telemetry` empty in RUM search | Expected; telemetry is in logs, not RUM events |
| `plugin:datadog` MCP `ENOTFOUND` | That server is unconfigured; use another connected Datadog MCP |
| Event seen but `@effective_sample_rate` < 100 | A sampling layer wasn't overridden |
| Result is huge | Don't use `extra_fields: ["*"]` beyond `limit: 1`; list the fields you need |

## Fallback: local mock server

If Datadog can't be reached, assert the payload locally with the integration test runner and mock server (`make ui-test`, see `dd-sdk-ios:running-tests`). It checks the payload but not that it reaches or is understood by the backend.
