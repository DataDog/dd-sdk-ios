# Flags performance benchmark (iOS simulator)

This harness measures the released `DatadogFlags` SDK and the Datadog OpenFeature provider.
It is a first-pass benchmark for the cross-SDK FFE performance suite.
It is not part of the SDK build or CI.

## Versions

- `dd-sdk-ios` 3.23.0 (remote package, exact version).
- `dd-openfeature-provider-swift` 0.3.0 (remote package, exact version).
- OpenFeature `swift-sdk` 0.3.x.

The app does not use the local SDK sources.

## What one launch does

The driver passes a configuration in `BENCH_CONFIG` (base64 JSON). The app runs one measurement, prints one `BENCH_RESULT` JSON line, and exits.

All marks are milliseconds from the start of the run (before `Datadog.initialize`):

| Mark | Meaning |
|---|---|
| `core_init_done` | `Datadog.initialize` returned. |
| `init_start` | Time to ready starts: the `Flags.enable` call. |
| `flags_enable_done` | `Flags.enable` returned. |
| `provider_created` | `DatadogProvider()` returned. |
| `set_provider_start` | `OpenFeatureAPI.setProviderAndWait(provider:initialContext:)` called. |
| `request_sent` | `network[0].request_sent_ms`. The SDK created the precompute data task. |
| `response_received` | `network[0].response_received_ms`. The URLSession completion handler ran. |
| `first_flags` / `first_value` | `FlagsClient.onFirstFlags` fired, and the probe flag was read. With a cache, this is the time to the first cached value. |
| `ready_event` | First OpenFeature `.ready` event. |
| `provider_initialized` | `setProviderAndWait` returned. This is OpenFeature provider READY. |
| `cache_written` | Modification time of `Library/Caches/com.datadoghq/v2/*/1/flags/default`. |

Time to ready = `provider_initialized - init_start`.

### Limits of the marks

- `request_sent` and `response_received` come from a swizzle of `-[NSURLSession dataTaskWithRequest:completionHandler:]`. The released SDK has no public hook for these points.
- `parse_done` is not available. The SDK decodes the response and installs the flags in one internal step. The interval `response_received → provider_initialized` contains decode, install, and the OpenFeature callbacks.
- `cache_written` uses the file modification time. The poll interval does not change the value.
- The simulator clock (`CLOCK_UPTIME_RAW`) has a resolution of about 42 ns. Each lookup result includes `clock_overhead`.

## Modes

- `startup`: initialize and wait for READY. The driver uses it for cold and warm runs.
- `lookup`: after READY, call `get{Boolean,String,Integer,Double,Object}Details` on the OpenFeature client. Each call is timed on its own (100,000 calls, 1,000 warm-up calls).
- `workflow`: for each workflow flag, set its matching context, check the variant against the expected variant, and time 100,000 evaluations.

## Run

```bash
xcodebuild build -project FlagsPerf.xcodeproj -scheme FlagsPerf -configuration Release \
  -destination "generic/platform=iOS Simulator" -derivedDataPath .build/dd \
  -clonedSourcePackagesDirPath .build/spm CODE_SIGNING_ALLOWED=NO
```

```bash
BENCH_CLIENT_TOKEN_SMALL=... BENCH_CLIENT_TOKEN_LARGE=... python3 run_bench.py --udid <UDID> --inputs inputs.json --out results/raw
```

```bash
python3 to_perf_results.py --raw results/raw --out <ffe-system-test-data>/performance-suites/results/2026-12-first-pass/ios
```

`run_locked.sh` takes the Mac lock `/tmp/ffe-perf-mac.lock`, shuts down other booted simulators, erases and boots its own iPhone 17 Pro (iOS 26.5) simulator, runs the driver, and shuts the simulator down before it releases the lock. The driver waits for a 1-minute load average below 6.0 before each stage and records the load before and after.

`inputs.json` holds one entry per profile: `name`, `dd_env`, `token_env` (the name of the environment variable with the client token), `probe_key`, `lookup_keys` (one flag key per type), and `workflows` (flag key, type, context, expected variant). `make_inputs.py` builds it from `ffe-system-test-data/performance-suites`.

The driver never writes or prints the client token.
