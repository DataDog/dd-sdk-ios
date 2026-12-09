/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#include "MonoSignalForwarding.h"
#include "MonoSignalForwarding_testing.h"

#include <dlfcn.h>
#include <mach-o/getsect.h>
#include <objc/runtime.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ucontext.h>
#include <unistd.h>

// Same approach as dd-sdk-android (RUM-19503, `signal-monitor.c`): when the handler that KSCrash replaced belongs
// to Mono, the faults Mono can recover from go to Mono first. If Mono recovers (it moved PC or SP to throw a
// `NullReferenceException`), the signal isn't a crash: KSCrash isn't called, so it neither reports it nor disables
// its monitors. Every other fault goes to KSCrash, as without forwarding.
//
// Unlike Android, Mono's API isn't always exported on iOS: on device, Mono is linked statically into the app
// executable, which only exports the symbols in its `-exported_symbols_list` (dotnet/macios). Without that API, the
// .NET runtime is detected by its `XamarinGCHandle` Objective-C class, and a fault is treated as managed code when its
// PC is in the app executable, where the AOT-compiled managed code is.

_Static_assert(ATOMIC_BOOL_LOCK_FREE == 2, "atomic bools must be lock-free in a signal handler");
_Static_assert(ATOMIC_POINTER_LOCK_FREE == 2, "atomic pointers must be lock-free in a signal handler");

/// SIGFPE isn't forwarded: integer division by zero doesn't trap on arm64, so Mono doesn't rely on it there.
static const int forwarded_signals[] = { SIGSEGV, SIGBUS };
#define FORWARDED_SIGNALS_COUNT (sizeof(forwarded_signals) / sizeof(forwarded_signals[0]))

/// Mono's and KSCrash's actions for each forwarded signal. Written before `forwarding_enabled` is published and
/// before our handler is installed, and never changed while it's installed.
static struct sigaction mono_actions[FORWARDED_SIGNALS_COUNT];
static struct sigaction kscrash_actions[FORWARDED_SIGNALS_COUNT];
static atomic_bool forwarding_enabled[FORWARDED_SIGNALS_COUNT];

/// Set by `dd_mono_forwarding_capture_previous_handlers` when the previous handlers belong to Mono.
static _Atomic(dd_mono_find_managed_code_fn) find_managed_code = NULL;
static _Atomic(dd_mono_get_current_domain_fn) get_current_domain = NULL;

/// Set instead when Mono's API isn't exported: the app executable's code, which holds Mono and the AOT-compiled
/// managed code.
static _Atomic(uintptr_t) executable_code_start = 0;
static _Atomic(uintptr_t) executable_code_end = 0;

static bool mono_api_ignored = false;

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

/// Whether the forwarding handler is installed. Crash Reporting can be enabled more than once, and by then the current
/// handlers are the forwarding handler itself: capturing them again would make it forward to itself.
static bool forwarding_installed(void) {
    for (size_t i = 0; i < FORWARDED_SIGNALS_COUNT; i++) {
        if (atomic_load_explicit(&forwarding_enabled[i], memory_order_acquire)) {
            return true;
        }
    }
    return false;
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

/// Whether `action` is a handler from the app executable of a .NET for iOS app, which defines the runtime's
/// `XamarinGCHandle` class. If so, returns the executable's code range.
static bool find_dotnet_executable(const struct sigaction *action, uintptr_t *code_start, uintptr_t *code_end) {
    void *address = handler_address(action);
    Dl_info handler_image;
    if (address == NULL || dladdr(address, &handler_image) == 0 || handler_image.dli_fbase == NULL) {
        return false;
    }
    Class runtime_class = objc_getClass("XamarinGCHandle");
    Dl_info class_image;
    if (runtime_class == Nil || dladdr((const void *)runtime_class, &class_image) == 0 ||
        class_image.dli_fbase != handler_image.dli_fbase) {
        return false;
    }
    unsigned long size = 0;
    const uint8_t *text = getsegmentdata((const struct mach_header_64 *)handler_image.dli_fbase, "__TEXT", &size);
    if (text == NULL || size == 0) {
        return false;
    }
    *code_start = (uintptr_t)text;
    *code_end = (uintptr_t)text + size;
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
    dd_mono_find_managed_code_fn find = NULL;
    dd_mono_get_current_domain_fn get_domain = NULL;
    bool has_mono_api = !mono_api_ignored;
    for (size_t i = 0; i < FORWARDED_SIGNALS_COUNT && has_mono_api; i++) {
        has_mono_api = find_mono_api(&previous[i], &find, &get_domain);
    }
    uintptr_t code_start = 0;
    uintptr_t code_end = 0;
    if (!has_mono_api) {
        find = NULL;
        get_domain = NULL;
        for (size_t i = 0; i < FORWARDED_SIGNALS_COUNT; i++) {
            if (!find_dotnet_executable(&previous[i], &code_start, &code_end)) {
                return false;
            }
        }
    }
    memcpy(mono_actions, previous, sizeof(mono_actions));
    atomic_store_explicit(&find_managed_code, find, memory_order_relaxed);
    atomic_store_explicit(&get_current_domain, get_domain, memory_order_relaxed);
    atomic_store_explicit(&executable_code_start, code_start, memory_order_relaxed);
    atomic_store_explicit(&executable_code_end, code_end, memory_order_relaxed);
    return true;
}

bool dd_mono_forwarding_install(void) {
    if (forwarding_installed()) {
        return true;
    }
    if (atomic_load_explicit(&find_managed_code, memory_order_relaxed) == NULL &&
        atomic_load_explicit(&executable_code_end, memory_order_relaxed) == 0) {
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
    for (size_t i = 0; i < FORWARDED_SIGNALS_COUNT; i++) {
        kscrash_actions[i] = current[i];
        atomic_store_explicit(&forwarding_enabled[i], true, memory_order_release);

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
static bool mono_may_recover(const siginfo_t *info, void *context) {
    uintptr_t pc = 0;
    uintptr_t sp = 0;
    if (info == NULL || !read_registers(context, &pc, &sp)) {
        return false;
    }
    const uintptr_t fault_address = (uintptr_t)info->si_addr;
    // A fault at PC is a jump to a bad address, not a data access.
    if (fault_address == pc || fault_address > implicit_null_check_limit) {
        return false;
    }
    const dd_mono_find_managed_code_fn find = atomic_load_explicit(&find_managed_code, memory_order_relaxed);
    const dd_mono_get_current_domain_fn get_domain = atomic_load_explicit(&get_current_domain, memory_order_relaxed);
    if (find != NULL && get_domain != NULL) {
        // As in Mono's handler: a thread without a current domain isn't running managed code.
        void *domain = get_domain();
        return domain != NULL && find(domain, (void *)pc) != NULL;
    }
    // Without Mono's API: managed code is AOT-compiled into the app executable.
    const uintptr_t code_start = atomic_load_explicit(&executable_code_start, memory_order_relaxed);
    const uintptr_t code_end = atomic_load_explicit(&executable_code_end, memory_order_relaxed);
    return pc >= code_start && pc < code_end;
}

static void call_action(const struct sigaction *action, int signum, siginfo_t *info, void *context) {
    if (action->sa_flags & SA_SIGINFO) {
        if (action->sa_sigaction != NULL) {
            action->sa_sigaction(signum, info, context);
        }
    } else if (action->sa_handler != SIG_DFL && action->sa_handler != SIG_IGN) {
        action->sa_handler(signum);
    }
}

void dd_mono_forwarding_handle_signal(int signum, siginfo_t *info, void *context) {
    const int i = signal_index(signum);
    if (i < 0 || !atomic_load_explicit(&forwarding_enabled[i], memory_order_acquire)) {
        return;
    }
    if (mono_may_recover(info, context)) {
        uintptr_t pc_before = 0;
        uintptr_t sp_before = 0;
        uintptr_t pc_after = 0;
        uintptr_t sp_after = 0;
        read_registers(context, &pc_before, &sp_before);
        call_action(&mono_actions[i], signum, info, context);
        read_registers(context, &pc_after, &sp_after);
        if (pc_after != pc_before || sp_after != sp_before) {
            // Execution resumes where Mono redirected the context: this isn't a crash.
            return;
        }
    }
    call_action(&kscrash_actions[i], signum, info, context);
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
    atomic_store_explicit(&find_managed_code, find, memory_order_relaxed);
    atomic_store_explicit(&get_current_domain, get_domain, memory_order_relaxed);
    atomic_store_explicit(&executable_code_start, 0, memory_order_relaxed);
    atomic_store_explicit(&executable_code_end, 0, memory_order_relaxed);
    atomic_store_explicit(&forwarding_enabled[i], true, memory_order_release);
}

void dd_mono_forwarding_set_executable_range_for_testing(int signum,
                                                         const struct sigaction *mono,
                                                         const struct sigaction *kscrash,
                                                         uintptr_t code_start,
                                                         uintptr_t code_end) {
    const int i = signal_index(signum);
    if (i < 0) {
        return;
    }
    mono_actions[i] = *mono;
    kscrash_actions[i] = *kscrash;
    atomic_store_explicit(&find_managed_code, NULL, memory_order_relaxed);
    atomic_store_explicit(&get_current_domain, NULL, memory_order_relaxed);
    atomic_store_explicit(&executable_code_start, code_start, memory_order_relaxed);
    atomic_store_explicit(&executable_code_end, code_end, memory_order_relaxed);
    atomic_store_explicit(&forwarding_enabled[i], true, memory_order_release);
}

void dd_mono_forwarding_ignore_mono_api_for_testing(bool ignore) {
    mono_api_ignored = ignore;
}

void dd_mono_forwarding_reset_for_testing(void) {
    for (size_t i = 0; i < FORWARDED_SIGNALS_COUNT; i++) {
        atomic_store_explicit(&forwarding_enabled[i], false, memory_order_release);
    }
    memset(mono_actions, 0, sizeof(mono_actions));
    memset(kscrash_actions, 0, sizeof(kscrash_actions));
    atomic_store_explicit(&find_managed_code, NULL, memory_order_relaxed);
    atomic_store_explicit(&get_current_domain, NULL, memory_order_relaxed);
    atomic_store_explicit(&executable_code_start, 0, memory_order_relaxed);
    atomic_store_explicit(&executable_code_end, 0, memory_order_relaxed);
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
