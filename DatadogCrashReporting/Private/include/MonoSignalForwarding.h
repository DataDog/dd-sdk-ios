/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#ifndef DD_MONO_SIGNAL_FORWARDING_H_
#define DD_MONO_SIGNAL_FORWARDING_H_

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Lets Mono (.NET MAUI) handle the faults it can recover from before KSCrash reports them.
 *
 * Mono turns null accesses in compiled C# code into `NullReferenceException` through its own SIGSEGV and SIGBUS
 * handlers. KSCrash installs its handlers after Mono's, so without forwarding every caught `NullReferenceException`
 * is reported as a crash and disables crash reporting for the rest of the session.
 *
 * The forwarding handler sends Mono first the faults it can recover from, and every other fault to KSCrash.
 * Call `dd_mono_forwarding_capture_previous_handlers()` right before KSCrash installs, and
 * `dd_mono_forwarding_install()` right after. Without Mono, nothing is installed.
 */

/**
 * Saves the current SIGSEGV and SIGBUS handlers and checks whether they belong to Mono, through the
 * `mono_jit_info_table_find` and `mono_domain_get` exports of the handler's image.
 *
 * Does nothing if the forwarding handler is already installed (Crash Reporting enabled more than once).
 *
 * @return `true` if both handlers belong to Mono, or if forwarding is already installed.
 */
bool dd_mono_forwarding_capture_previous_handlers(void);

/**
 * If the captured handlers belong to Mono, saves the SIGSEGV and SIGBUS handlers installed since then (KSCrash's)
 * and installs the forwarding handler on top of them.
 *
 * Does nothing if it's already installed.
 *
 * @return `true` if the forwarding handler is installed for both signals.
 */
bool dd_mono_forwarding_install(void);

#ifdef __cplusplus
}
#endif

#endif /* DD_MONO_SIGNAL_FORWARDING_H_ */
