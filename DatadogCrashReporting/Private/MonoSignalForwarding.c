/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#include "MonoSignalForwarding.h"
#include "MonoSignalForwarding_testing.h"

#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ucontext.h>

// Same approach as dd-sdk-android (RUM-19503, `signal-monitor.c`): when the handler that KSCrash replaced belongs
// to Mono, the faults Mono can recover from go to Mono first. If Mono recovers (it moved PC or SP to throw a
// `NullReferenceException`), the signal isn't a crash: KSCrash isn't called, so it neither reports it nor disables
// its monitors. Every other fault goes to KSCrash, as without forwarding.
//
// Forwarding needs Mono's `mono_jit_info_table_find` and `mono_domain_get` exports, to tell managed code from native
// code. Without them, nothing is installed: a native fault sent to Mono first would be lost, since Mono's native crash
// handler resets SIGABRT and SIGILL to their defaults before aborting. On device, Mono is linked statically into the
// app executable, which only exports the symbols in its `-exported_symbols_list` (dotnet/macios), so the app (or the
// .NET MAUI SDK) has to export them.

_Static_assert(ATOMIC_BOOL_LOCK_FREE == 2, "atomic bools must be lock-free in a signal handler");

/// SIGFPE isn't forwarded: integer division by zero doesn't trap on arm64, so Mono doesn't rely on it there.
static const int forwarded_signals[] = { SIGSEGV, SIGBUS };
#define FORWARDED_SIGNALS_COUNT (sizeof(forwarded_signals) / sizeof(forwarded_signals[0]))

/// Mono's and KSCrash's actions for each forwarded signal, and Mono's API. Written before `forwarding_enabled` is
/// published and before our handler is installed, and never changed while it's installed.
static struct sigaction mono_actions[FORWARDED_SIGNALS_COUNT];
static struct sigaction kscrash_actions[FORWARDED_SIGNALS_COUNT];
static dd_mono_find_managed_code_fn find_managed_code = NULL;
static dd_mono_get_current_domain_fn get_current_domain = NULL;

/// Whether the forwarding handler is installed, for both signals.
static atomic_bool forwarding_enabled = false;

/// Mono's implicit null checks only cover addresses up to 4 KB, whatever the system page size (16 KB on iOS arm64):
/// `mono_is_addr_implicit_null_check` compares with `mono_target_pagesize()`, which is 4 KB on all targets. Faults above
/// it are native crashes for Mono, which may chain them to the default handler before KSCrash writes its report.
static const uintptr_t implicit_null_check_limit = 4 * 1024;

static int signal_index(int signum) {
    for (int i = 0; i < (int)FORWARDED_SIGNALS_COUNT; i++) {
        if (forwarded_signals[i] == signum) {
            return i;
        }
    }
    return -1;
}

static bool forwarding_installed(void) {
    return atomic_load_explicit(&forwarding_enabled, memory_order_acquire);
}

// MARK: - Registers

static bool read_registers(const void *context, uintptr_t *pc, uintptr_t *sp) {
    if (context == NULL) {
        return false;
    }
    const ucontext_t *uc = (const ucontext_t *)context;
    if (uc->uc_mcontext == NULL) {
        return false;
    }
#if defined(__arm64__)
    // The accessors strip pointer authentication on arm64e.
    *pc = (uintptr_t)__darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
    *sp = (uintptr_t)__darwin_arm_thread_state64_get_sp(uc->uc_mcontext->__ss);
#elif defined(__x86_64__)
    *pc = (uintptr_t)uc->uc_mcontext->__ss.__rip;
    *sp = (uintptr_t)uc->uc_mcontext->__ss.__rsp;
#else
    return false;
#endif
    return true;
}

// MARK: - Signal handler

/// Whether Mono can recover from the fault by throwing a managed exception, with the same tests as Mono's handler:
/// a data access at an address up to 4 KB (an implicit null check), in managed code.
static bool mono_may_recover(const siginfo_t *info, uintptr_t pc) {
    const uintptr_t fault_address = (uintptr_t)info->si_addr;
    // A fault at PC is a jump to a bad address, not a data access.
    if (fault_address == pc || fault_address > implicit_null_check_limit) {
        return false;
    }
    // As in Mono's handler: a thread without a current domain isn't running managed code.
    void *domain = get_current_domain();
    return domain != NULL && find_managed_code(domain, (void *)pc) != NULL;
}

void dd_mono_forwarding_handle_signal(int signum, siginfo_t *info, void *context) {
    const int i = signal_index(signum);
    if (i < 0 || !forwarding_installed()) {
        return;
    }
    // Both handlers are `SA_SIGINFO` ones.
    uintptr_t pc = 0;
    uintptr_t sp = 0;
    if (info != NULL && read_registers(context, &pc, &sp) && mono_may_recover(info, pc)) {
        mono_actions[i].sa_sigaction(signum, info, context);
        uintptr_t pc_after = 0;
        uintptr_t sp_after = 0;
        read_registers(context, &pc_after, &sp_after);
        if (pc_after != pc || sp_after != sp) {
            // Execution resumes where Mono redirected the context: this isn't a crash.
            return;
        }
    }
    kscrash_actions[i].sa_sigaction(signum, info, context);
}

// MARK: - Testing

void dd_mono_forwarding_set_for_testing(int signum,
                                        const struct sigaction *mono,
                                        const struct sigaction *kscrash,
                                        dd_mono_find_managed_code_fn find,
                                        dd_mono_get_current_domain_fn get_domain) {
    const int i = signal_index(signum);
    if (i < 0) {
        return;
    }
    mono_actions[i] = *mono;
    kscrash_actions[i] = *kscrash;
    find_managed_code = find;
    get_current_domain = get_domain;
    atomic_store_explicit(&forwarding_enabled, true, memory_order_release);
}

void dd_mono_forwarding_reset_for_testing(void) {
    atomic_store_explicit(&forwarding_enabled, false, memory_order_release);
    memset(mono_actions, 0, sizeof(mono_actions));
    memset(kscrash_actions, 0, sizeof(kscrash_actions));
    find_managed_code = NULL;
    get_current_domain = NULL;
}

typedef struct {
    ucontext_t context;
    _STRUCT_MCONTEXT machine_context;
} test_context_t;

void *dd_mono_test_context_create(uintptr_t pc, uintptr_t sp) {
    test_context_t *test_context = calloc(1, sizeof(test_context_t));
    if (test_context == NULL) {
        return NULL;
    }
    test_context->context.uc_mcontext = &test_context->machine_context;
    dd_mono_test_context_set_pc(test_context, pc);
#if defined(__arm64__)
    __darwin_arm_thread_state64_set_sp(test_context->machine_context.__ss, (void *)sp);
#elif defined(__x86_64__)
    test_context->machine_context.__ss.__rsp = sp;
#endif
    return test_context;
}

void dd_mono_test_context_destroy(void *context) {
    free(context);
}

uintptr_t dd_mono_test_context_get_pc(void *context) {
    uintptr_t pc = 0;
    uintptr_t sp = 0;
    read_registers(context, &pc, &sp);
    return pc;
}

void dd_mono_test_context_set_pc(void *context, uintptr_t pc) {
    test_context_t *test_context = (test_context_t *)context;
#if defined(__arm64__)
    __darwin_arm_thread_state64_set_pc_fptr(test_context->machine_context.__ss, (void *)pc);
#elif defined(__x86_64__)
    test_context->machine_context.__ss.__rip = pc;
#endif
}
