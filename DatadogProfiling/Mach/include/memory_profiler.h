/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#ifndef DD_MEMORY_PROFILER_H_
#define DD_MEMORY_PROFILER_H_

#include "memory_allocation_window.h"
#include "memory_pprof.h"

#if defined(__APPLE__) && !TARGET_OS_WATCH && !TARGET_OS_OSX

#ifdef __cplusplus
extern "C" {
#endif

#define DD_PROFILING_MEMORY_SAMPLE_RATE_KEY "profiling_memory_sample_rate"

typedef enum {
    DD_MEMORY_CAPTURE_FAILED,
    DD_MEMORY_CAPTURE_IDLE,
    DD_MEMORY_CAPTURE_READY,
} dd_memory_capture_status_t;

typedef struct {
    /// Borrowed until the next capture, start or stop. A READY empty view records
    /// the final tracked object being freed. Serialize before this view expires.
    dd_memory_aggregation_view_t aggregation;
    /// Window origin since the Unix epoch and sleep-inclusive window duration.
    int64_t time_nanos;
    int64_t duration_nanos;
} dd_memory_capture_t;

/// Numeric diagnostics consumed at capture/stop boundaries on the owner queue.
/// Consumption resets reporting counters without clearing allocation records or
/// the live set. Repeated snapshots report only newly recorded/dropped allocations.
typedef struct {
    uint64_t sampled_allocations;
    uint64_t reentrant_skips;
    uint64_t recorder_storage_bytes;
    uint64_t encoder_storage_bytes;
    /// -1 means the path was not attempted; other values are hook status enums.
    int32_t swift_install_result;
    int32_t objc_install_result;
    dd_memory_closed_window_diagnostics_t window;
} dd_memory_profiler_diagnostics_t;

/// Returns counts frozen at capture/stop and the latest occupancy/high-water marks.
/// Includes the final discarded allocation window after stop. Repeated reads
/// return zero counts; lifetime peaks remain until the recorder restarts.
dd_memory_profiler_diagnostics_t dd_memory_profiler_consume_diagnostics(void);

/// Starts the process-wide memory sampler, or adopts it without clearing data.
/// Failure of either runtime hook disables both and releases the recorder.
/// Recorder allocation failure prevents restarting in the same process.
bool dd_memory_profiler_start(void);
/// Whether the current recording includes native launch coverage.
/// Cleared on stop; runtime starts do not create launch coverage.
/// Launch-profile emission is sampled separately by the Swift owner.
bool dd_memory_profiler_was_started_at_launch(void);
bool dd_memory_profiler_is_running(void);
bool dd_memory_profiler_is_paused(void);
/// Current window origin, or zero while stopped.
int64_t dd_memory_profiler_window_start_time_nanos(void);
/// Sleep-inclusive elapsed age of the current window, including time paused.
/// Returns zero while stopped or when no valid elapsed age is available.
int64_t dd_memory_profiler_window_age_nanos(void);

/// Rejects new sampled allocations and drains admitted allocation observers.
/// Frees remain observed and the live set survives. Capture after pausing uses
/// the frozen end boundary. Resume starts a new active window at the current time.
void dd_memory_profiler_pause(void);
void dd_memory_profiler_resume(void);

/// Disables and drains both hooks before destroying their recorder.
/// Also releases the reusable encoder.
/// Capture and serialize any final window first. Repeated stops are harmless.
void dd_memory_profiler_stop(void);

/// Captures window allocation totals and the surviving live objects.
/// close_window also resets allocation records and advances the window origin.
/// Otherwise, allocation totals overlap subsequent captures of this window.
/// IDLE means no allocation records or dropped records in the window and
/// unchanged live occupancy since the preceding capture; READY may contain no
/// samples after the last free.
/// Start, pause, resume, capture, view consumption and stop must be serialized
/// by the background profiler owner, outside native observation callbacks.
dd_memory_capture_status_t dd_memory_profiler_capture(dd_memory_capture_t *capture,
                                                     bool close_window);

/// Serializes the current capture using the profiler's reusable native encoder.
/// The capture must still be valid; serialize before another capture, start or
/// stop. A zero-sample READY capture encodes the transition to an empty live set;
/// callers skip IDLE captures. Invalid input and encoding failures return empty bytes.
/// Encoded bytes are borrowed until the next serialization or stop. Copy them
/// before either operation, serializing lifecycle calls and byte consumption on
/// the background profiler queue, outside native observation callbacks.
dd_memory_pprof_view_t dd_memory_profiler_serialize(const dd_memory_capture_t *capture);

#ifdef __cplusplus
}
#endif

#endif // defined(__APPLE__) && !TARGET_OS_WATCH && !TARGET_OS_OSX
#endif // DD_MEMORY_PROFILER_H_
