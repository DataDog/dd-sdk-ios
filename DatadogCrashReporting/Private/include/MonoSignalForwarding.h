/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#ifndef DD_MONO_SIGNAL_FORWARDING_H_
#define DD_MONO_SIGNAL_FORWARDING_H_

#include <signal.h>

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
 */

/**
 * The forwarding handler for SIGSEGV and SIGBUS. If Mono recovers from the fault (it moved PC or SP to throw a
 * `NullReferenceException`), it returns without calling KSCrash.
 */
void dd_mono_forwarding_handle_signal(int signum, siginfo_t *info, void *context);

#ifdef __cplusplus
}
#endif

#endif /* DD_MONO_SIGNAL_FORWARDING_H_ */
