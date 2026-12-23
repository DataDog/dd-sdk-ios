/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#ifndef DD_MONO_SIGNAL_FORWARDING_H_
#define DD_MONO_SIGNAL_FORWARDING_H_

/**
 * Lets Mono (.NET MAUI) handle the faults it can recover from before KSCrash reports them.
 *
 * Mono turns null accesses in compiled C# code into `NullReferenceException` through its own SIGSEGV and SIGBUS
 * handlers. KSCrash installs its handlers after Mono's, so without forwarding every caught `NullReferenceException`
 * is reported as a crash and disables crash reporting for the rest of the session.
 *
 * The forwarding handler sends Mono first the faults it can recover from, and every other fault to KSCrash.
 */

#endif /* DD_MONO_SIGNAL_FORWARDING_H_ */
