/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#include "MonoSignalForwarding.h"
#include "MonoSignalForwarding_testing.h"

#include <dlfcn.h>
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

/// Whether the forwarding handler is installed, for both signals. Crash Reporting can be enabled more than once, and by
/// then the current handlers are the forwarding handler itself: capturing them again would make it forward to itself.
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

static void *handler_address(const struct sigaction *action) {
    if (!(action->sa_flags & SA_SIGINFO)) {
        return NULL;
    }
    void *address = NULL;
    memcpy(&address, &action->sa_sigaction, sizeof(address));
    return address;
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

// MARK: - Mono detection

/// Whether `action` is a handler from an image that exports Mono's embedding API. If so, returns that API.
static bool find_mono_api(const struct sigaction *action,
                          dd_mono_find_managed_code_fn *find,
                          dd_mono_get_current_domain_fn *get_domain) {
    void *address = handler_address(action);
    Dl_info handler_image;
    if (address == NULL || dladdr(address, &handler_image) == 0 || handler_image.dli_fname == NULL) {
        return false;
    }
    void *image = dlopen(handler_image.dli_fname, RTLD_NOW | RTLD_NOLOAD);
    if (image == NULL) {
        return false;
    }
    void *find_symbol = dlsym(image, "mono_jit_info_table_find");
    void *domain_symbol = dlsym(image, "mono_domain_get");
    // Mono is never unloaded, so its functions stay valid without our reference.
    dlclose(image);
    // `dlsym` also searches the image's dependencies: only Mono's own image counts, not one linking it.
    Dl_info find_image;
    Dl_info domain_image;
    if (find_symbol == NULL || domain_symbol == NULL ||
        dladdr(find_symbol, &find_image) == 0 || find_image.dli_fbase != handler_image.dli_fbase ||
        dladdr(domain_symbol, &domain_image) == 0 || domain_image.dli_fbase != handler_image.dli_fbase) {
        return false;
    }
    memcpy(find, &find_symbol, sizeof(*find));
    memcpy(get_domain, &domain_symbol, sizeof(*get_domain));
    return true;
}

/// Signals for which Mono always installs handlers other than its SIGSEGV/SIGBUS one
/// (`mono_runtime_posix_install_handlers` in mini-posix.c).
static const int mono_other_signals[] = { SIGFPE, SIGABRT, SIGILL };
#define MONO_OTHER_SIGNALS_COUNT (sizeof(mono_other_signals) / sizeof(mono_other_signals[0]))

/// Whether the current handlers have Mono's layout: one handler for both SIGSEGV and SIGBUS, and other handlers from
/// the same image for SIGFPE, SIGABRT and SIGILL. With Mono linked statically, another handler in the app executable
/// also passes the image check; a crash reporter usually installs one handler for every signal, so it doesn't match.
static bool has_mono_handler_layout(const struct sigaction previous[FORWARDED_SIGNALS_COUNT]) {
    _Static_assert(FORWARDED_SIGNALS_COUNT == 2, "SIGSEGV and SIGBUS");
    void *fault_handler = handler_address(&previous[0]);
    Dl_info fault_image;
    if (fault_handler == NULL || handler_address(&previous[1]) != fault_handler ||
        dladdr(fault_handler, &fault_image) == 0) {
        return false;
    }
    for (size_t i = 0; i < MONO_OTHER_SIGNALS_COUNT; i++) {
        struct sigaction other;
        if (sigaction(mono_other_signals[i], NULL, &other) != 0) {
            return false;
        }
        void *other_handler = handler_address(&other);
        Dl_info other_image;
        if (other_handler == NULL || other_handler == fault_handler || dladdr(other_handler, &other_image) == 0 ||
            other_image.dli_fbase != fault_image.dli_fbase) {
            return false;
        }
    }
    return true;
}

bool dd_mono_forwarding_capture_previous_handlers(void) {
    if (forwarding_installed()) {
        return true;
    }
    struct sigaction previous[FORWARDED_SIGNALS_COUNT];
    for (size_t i = 0; i < FORWARDED_SIGNALS_COUNT; i++) {
        if (sigaction(forwarded_signals[i], NULL, &previous[i]) != 0) {
            return false;
        }
    }
    if (!has_mono_handler_layout(previous)) {
        return false;
    }
    // The layout guarantees SIGSEGV and SIGBUS share one handler, so checking one of them is enough.
    if (!find_mono_api(&previous[0], &find_managed_code, &get_current_domain)) {
        return false;
    }
    memcpy(mono_actions, previous, sizeof(mono_actions));
    return true;
}

bool dd_mono_forwarding_install(void) {
    if (forwarding_installed()) {
        return true;
    }
    if (find_managed_code == NULL) {
        return false;
    }
    struct sigaction current[FORWARDED_SIGNALS_COUNT];
    for (size_t i = 0; i < FORWARDED_SIGNALS_COUNT; i++) {
        if (sigaction(forwarded_signals[i], NULL, &current[i]) != 0) {
            return false;
        }
        // Nothing replaced Mono's handler (KSCrash didn't install): forwarding would change nothing.
        void *current_handler = handler_address(&current[i]);
        if (current_handler == NULL || current_handler == handler_address(&mono_actions[i])) {
            return false;
        }
    }
    memcpy(kscrash_actions, current, sizeof(kscrash_actions));
    atomic_store_explicit(&forwarding_enabled, true, memory_order_release);
    for (size_t i = 0; i < FORWARDED_SIGNALS_COUNT; i++) {
        // Same flags and mask as KSCrash's handler, so KSCrash runs as if the kernel called it.
        struct sigaction forwarding = current[i];
        forwarding.sa_sigaction = dd_mono_forwarding_handle_signal;
        forwarding.sa_flags |= SA_SIGINFO;
        if (sigaction(forwarded_signals[i], &forwarding, NULL) != 0) {
            return false;
        }
    }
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
    // Both handlers are `SA_SIGINFO` ones: capture and install reject any other.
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
