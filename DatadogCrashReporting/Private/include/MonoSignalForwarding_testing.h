/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#ifndef DD_MONO_SIGNAL_FORWARDING_TESTING_H_
#define DD_MONO_SIGNAL_FORWARDING_TESTING_H_

#include <signal.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Mono's `mono_jit_info_table_find`: the managed method containing `address`, or NULL. */
typedef void *(*dd_mono_find_managed_code_fn)(void *domain, void *address);
/** Mono's `mono_domain_get`: the current thread's domain, or NULL if it isn't running managed code. */
typedef void *(*dd_mono_get_current_domain_fn)(void);

/** The forwarding handler installed by `dd_mono_forwarding_install`. */
void dd_mono_forwarding_handle_signal(int signum, siginfo_t *info, void *context);

/**
 * Sets the state `dd_mono_forwarding_install` sets for `signum` (SIGSEGV or SIGBUS), without changing the
 * process signal handlers.
 */
void dd_mono_forwarding_set_for_testing(int signum,
                                        const struct sigaction *mono,
                                        const struct sigaction *kscrash,
                                        dd_mono_find_managed_code_fn find,
                                        dd_mono_get_current_domain_fn get_domain);

/**
 * Same as `dd_mono_forwarding_set_for_testing`, for when Mono's API isn't exported (device builds): faults are
 * forwarded to Mono when PC is in `[code_start, code_end)`, the app executable that holds Mono and the AOT-compiled
 * managed code.
 */
void dd_mono_forwarding_set_executable_range_for_testing(int signum,
                                                         const struct sigaction *mono,
                                                         const struct sigaction *kscrash,
                                                         uintptr_t code_start,
                                                         uintptr_t code_end);

/** Makes `dd_mono_forwarding_capture_previous_handlers` behave as if Mono's API wasn't exported. */
void dd_mono_forwarding_ignore_mono_api_for_testing(bool ignore);

/** Clears all forwarding state. Doesn't change the process signal handlers. */
void dd_mono_forwarding_reset_for_testing(void);

/** A signal context (`ucontext_t`) with the given instruction and stack pointers. Free it with `..._destroy`. */
void *dd_mono_test_context_create(uintptr_t pc, uintptr_t sp);
void dd_mono_test_context_destroy(void *context);
uintptr_t dd_mono_test_context_get_pc(void *context);
void dd_mono_test_context_set_pc(void *context, uintptr_t pc);

#ifdef __cplusplus
}
#endif

#endif /* DD_MONO_SIGNAL_FORWARDING_TESTING_H_ */
