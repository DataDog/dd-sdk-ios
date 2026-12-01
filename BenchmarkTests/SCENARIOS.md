# Benchmark scenarios

This catalog covers every `BENCHMARK_SCENARIO` value registered in [SyntheticScenario.swift](Runner/Scenarios/SyntheticScenario.swift). See the [README](README.md) for project setup, environment variables, and `bench://` launch commands.

## Available scenarios

The features below describe an `instrumented` run. Baseline differences are listed separately.

| `BENCHMARK_SCENARIO` | Instrumented features | Workload and controls |
| --- | --- | --- |
| `sessionReplay` | RUM and Session Replay, view-tree pipeline | UIKit component catalog. Navigate and interact with controls to exercise recording. |
| `sessionReplayCompositionTree` | RUM and Session Replay, composition-tree pipeline | Same UIKit catalog and interactions, using composition-tree recording. |
| `sessionReplaySwiftUI` | RUM and Session Replay, SwiftUI view-tree support | SwiftUI component catalog. Navigate and interact with controls and privacy examples. |
| `sessionReplaySwiftUICompositionTree` | RUM and Session Replay, composition-tree pipeline | Same SwiftUI catalog and interactions, using composition-tree recording. |
| `logsCustom` | Logs | Configure a log message, level, attribute payload, batch size, interval, and repetition, then select **Start Logging**. |
| `logsHeavyTraffic` | Logs | Scrolling list of 1,000 remote images. Each appearing row emits a log batch; scroll to sustain traffic. The gear opens logging settings. |
| `trace` | Trace | Select **Send** to create a root span and an optional child-span tree. Configure names, error status, children, depth, and delay. |
| `rumManual` | RUM | Generate manual view, action, resource, or error events with **Send**. Configure batch size and interval, and optionally repeat until stopped. |
| `rumAuto` | RUM automatic UIKit/SwiftUI view and action tracking | Browse the Characters, Locations, Episodes, and Docs tabs of a mixed UIKit/SwiftUI Rick and Morty app. |
| `continuousProfiling` | RUM, CPU profiling, and memory profiling | Automatically runs bounded CPU and class-allocation work in the background. Includes status, Start/Stop, and long-task/app-hang triggers. |
| `profilingCPU` | RUM and CPU profiling | Controls for long tasks, app hangs, and custom operations. Select a signal, configure it, and select **Send**. |
| `profilingHeavyAllocations` | RUM and memory profiling | Allocation storm with status, configurable producer count, Start/Stop, and an app-hang trigger. |
| `timeseries` | Automatic RUM tracking and experimental timeseries collection | Reuses the `rumAuto` browsing workload with default timeseries collection enabled. |

## Baselines

- Session Replay, Logs, Trace, `rumManual`, `rumAuto`, and all three profiling scenarios use the default baseline, which does not initialize the SDK.
- `timeseries` keeps Core/RUM enabled in both runs. The baseline disables timeseries collection; the instrumented run enables its default configuration.

Application-launch profiling is disabled for the profiling scenarios. Run comparisons without the `DD_DEBUG` launch argument, which overrides profiling sample rates. After terminating a memory-instrumented run, cold-launch with `bench://stop`, terminate Runner, then launch the baseline. This consumes the previous launch's profiling settings without carrying native memory recording into the measured process.

## Workload details

### Session Replay

The [UIKit](Runner/Scenarios/SessionReplay/SessionReplayUIKit/SessionReplayScenario.swift) and [SwiftUI](Runner/Scenarios/SessionReplay/SessionReplaySwiftUI/SessionReplaySwiftUIScenario.swift) catalogs provide the same UI workload for their respective recording-pipeline variants. All four scenarios use 100% Session Replay sampling, mask sensitive inputs, leave images unmasked, and show touches. The view-tree configurations enable heatmaps.

### Logs

- [Custom logging](<Runner/Scenarios/Logs/LogsCustom /UI/LogsCustomContentView.swift>) defaults to INFO, Small attribute payloads, 10 logs per batch, a five-second interval, and repetition off. With repetition enabled, the first batch is sent on the first timer tick. The batch-size control is labelled “Logs per Second” in the UI; it controls logs per batch.
- [Heavy traffic](Runner/Scenarios/Logs/LogsHeavyTraffic/UI/LogsHeavyTrafficContentView.swift) defaults to INFO, Small attribute payloads, and 10 logs per appearing image. Image loading depends on `picsum.photos`.

Both logging screens offer DEBUG, INFO, NOTICE, WARN, ERROR, and CRITICAL levels, with Small, Medium, and Large attribute payloads.

### Trace and RUM

- [Trace](Runner/Scenarios/Trace/UI/TraceContentView.swift) defaults to no child spans, depth 1, a 100 ms child delay, and errors off.
- [Manual RUM](Runner/Scenarios/RUM/RUMManual/UI/RUMManualContentView.swift) defaults to View events, five events per batch, a two-second repeat interval, and repetition off. Its “Events per Second” control sets the batch size.
- [Automatic RUM](Runner/Scenarios/RUM/RUMAuto/RUMAutoScenario.swift) exercises UIKit and SwiftUI navigation and actions. Its data comes from the Rick and Morty API, and Docs opens the API documentation in a web view. The scenario configuration enables automatic view/action tracking.
- [Timeseries](Runner/Scenarios/RUM/Timeseries/TimeseriesScenario.swift) uses that same UI to compare default timeseries collection against the RUM-only baseline.

### Profiling

All three modes share their instrumentation setup in [ProfilingScenario.swift](Runner/Scenarios/Profiling/ProfilingScenario.swift).

**Continuous CPU and memory:** [the workload screen](Runner/Scenarios/Profiling/UI/ContinuousProfilingContentView.swift) creates 1,024 immutable class-backed models per batch, filters and sorts them in a background child task, and keeps 128 results alive during the 500 ms pause between batches. It shows workload status and Start/Stop controls without publishing batch results or progress. Work starts automatically while visible and active and runs until stopped. Batches create RUM operations with profiling options to label the continuous CPU profile; these calls are no-ops in the SDK-disabled baseline. Separate buttons block the main thread for 200 ms to trigger a long task or one second to trigger an app hang, using the scenario's 100 ms long-task and 400 ms app-hang thresholds.

**CPU signals:** [the signal screen](Runner/Scenarios/Profiling/UI/ProfilingContentView.swift) defaults to a 200 ms long task, a one-second app hang, or a two-second background operation. Durations and operation failure are configurable.

**Heavy allocations:** [the allocation-storm screen](Runner/Scenarios/Profiling/UI/MemoryProfilingContentView.swift) alternates Swift and Objective-C objects with 4 KiB inline payloads. It targets 51,200 allocations/sec and retains a ring of 16,384 objects, about 64 MiB of payload. Replacing entries drives deallocations. It starts idle with one producer; use the 1–8 producer selector and Start/Stop controls to run it. Producer selection keeps the aggregate target rate and retained payload fixed. The storm runs until stopped or its screen is dismissed; S8S controls the measurement duration.

While allocations are running, **Trigger app hang (1 s)** blocks the main thread above the configured 400 ms app-hang threshold. Have S8S trigger app hangs repeatedly during the allocation phase so memory-only runs exercise correlated heap-profile storage and upload, as well as recording and encoding. A tracked view alone does not provide recurring heap correlations, and ordinary RUM operation steps do not qualify heap-only profiles. Match the app-hang interactions in baseline and instrumented runs.

The screen describes the workload and shows Running/Stopped status. CPU usage, memory footprint, and FPS come from the Runner's shared benchmark collection; the allocation workload does not publish periodic UI updates.

## Launch and switching

The Runner uses the UIKit scene lifecycle, including on iOS 27. The `bench://start` and `bench://stop` URLs work on cold launch and while the app is running. A cold-launch URL takes precedence over the environment-selected scenario. See [Run a scenario](README.md#run-a-scenario) for the command syntax.
