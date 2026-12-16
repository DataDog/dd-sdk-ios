/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit
import DatadogInternal

internal protocol FlagsRepositoryProtocol {
    var clientName: String { get }

    var context: FlagsEvaluationContext? { get }

    var state: FlagsStateObservable { get }

    func setEvaluationContext(
        _ context: FlagsEvaluationContext,
        completion: @escaping (Result<Void, FlagsError>) -> Void
    )

    func flagAssignment(for key: String) -> FlagAssignment?

    func evaluationSnapshot(for key: String) -> FlagEvaluationSnapshot

    func flagAssignments() -> [String: FlagAssignment]?

    func onFirstFlags(_ listener: @escaping FlagsClientEventListener) -> any FlagsSubscription
    func assignmentsSnapshot() -> FlagsData?

    func reset()

    func flush()
}

/// The age limits of served flags, normalized. `nil` or `.infinity` is no limit, and a negative value or NaN is 0.
/// A `staleAfter` that is not less than `expireAfter` is ignored: the flags expire without a stale period.
internal struct FlagsAgeLimits: Equatable {
    static let staleAfterNotLessThanExpireAfterWarning =
        "`staleAfter` is not less than `expireAfter`, so flags expire before they become stale."

    let staleAfter: TimeInterval?
    let expireAfter: TimeInterval?
    let staleAfterIsIgnored: Bool

    init(staleAfter: TimeInterval?, expireAfter: TimeInterval?) {
        let staleAfter = Self.normalized(staleAfter)
        let expireAfter = Self.normalized(expireAfter)
        if let staleAfter, let expireAfter, staleAfter >= expireAfter {
            self.staleAfter = nil
            self.staleAfterIsIgnored = true
        } else {
            self.staleAfter = staleAfter
            self.staleAfterIsIgnored = false
        }
        self.expireAfter = expireAfter
    }

    private static func normalized(_ limit: TimeInterval?) -> TimeInterval? {
        guard let limit, limit != .infinity else {
            return nil
        }
        return limit.isNaN ? 0 : max(0, limit)
    }
}

internal struct FlagEvaluationSnapshot {
    let context: FlagsEvaluationContext?
    let assignment: FlagAssignment?
    let telemetryOptedOut: Bool
    let observeFullEvaluationData: Bool
    var requestedContext: FlagsEvaluationContext? = nil
    var error: FlagEvaluationError? = nil
}

/// Retain decisions only while their subjects have installed or pending assignments.
internal struct SubjectTelemetryPolicy {
    private var requestedSubject: String?
    private var decisions: [String: Bool] = [:]
    private var pending: [String: Int] = [:]

    mutating func begin(_ context: FlagsEvaluationContext, installed: FlagsEvaluationContext?) {
        requestedSubject = context.targetingKey
        decisions[context.targetingKey] = Self.isOptedOut(context)
        pending[context.targetingKey, default: 0] += 1
        prune(installed: installed)
    }

    mutating func finish(_ subject: String, installed: FlagsEvaluationContext?) {
        if let count = pending[subject] {
            pending[subject] = count > 1 ? count - 1 : nil
        }
        prune(installed: installed)
    }

    mutating func install(_ context: FlagsEvaluationContext?) {
        if let context, decisions[context.targetingKey] == nil {
            decisions[context.targetingKey] = Self.isOptedOut(context)
        }
        prune(installed: context)
    }

    /// Keeps the decision of assignments that the client drops before any context request, for example at
    /// `expireAfter`. The next requested context replaces it.
    mutating func keepUntilRequest(_ context: FlagsEvaluationContext) {
        guard requestedSubject == nil else {
            return
        }
        requestedSubject = context.targetingKey
        if decisions[context.targetingKey] == nil {
            decisions[context.targetingKey] = Self.isOptedOut(context)
        }
    }

    func isOptedOut(evaluating context: FlagsEvaluationContext?) -> Bool {
        let requested = requestedSubject.flatMap { decisions[$0] } ?? false
        let evaluated = context.map { decisions[$0.targetingKey] ?? Self.isOptedOut($0) } ?? false
        return requested || evaluated
    }

    private mutating func prune(installed: FlagsEvaluationContext?) {
        decisions = decisions.filter {
            $0.key == requestedSubject || $0.key == installed?.targetingKey || pending[$0.key] != nil
        }
    }

    private static func isOptedOut(_ context: FlagsEvaluationContext) -> Bool {
        context.attributes["dd_evaluation_telemetry_opt_out"] == .bool(true)
    }
}

/// A clock that the device owner cannot set. On Darwin, `CLOCK_MONOTONIC` also counts the time that the device sleeps.
internal enum FlagsMonotonicClock {
    static func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }
}

internal typealias FlagsInitializationTimeoutCancellation = () -> Void
internal typealias FlagsInitializationTimeoutScheduler = (
    TimeInterval,
    @escaping () -> Void
) -> FlagsInitializationTimeoutCancellation

private final class InitializationCompletion {
    typealias Completion = (Result<Void, FlagsError>) -> Void

    private let lock = NSLock()
    private var completion: Completion?
    private var cancelTimeout: FlagsInitializationTimeoutCancellation?

    init(completion: @escaping Completion) {
        self.completion = completion
    }

    func armTimeoutCancellation(_ cancellation: @escaping FlagsInitializationTimeoutCancellation) {
        lock.lock()
        if completion == nil {
            lock.unlock()
            cancellation()
        } else {
            cancelTimeout = cancellation
            lock.unlock()
        }
    }

    func take() -> Completion? {
        let (completion, cancelTimeout) = claim()
        cancelTimeout()
        return completion
    }

    /// Claims the completion. The caller cancels the timeout after it releases its own locks.
    func claim() -> (Completion?, cancelTimeout: () -> Void) {
        lock.lock()
        guard let completion else {
            lock.unlock()
            return (nil, {})
        }
        self.completion = nil
        let cancelTimeout = self.cancelTimeout
        self.cancelTimeout = nil
        lock.unlock()

        return (completion, { cancelTimeout?() })
    }
}

private struct PendingCacheReadCallback {
    let takeCompletion: () -> InitializationCompletion.Completion?
    let callback: (InitializationCompletion.Completion?) -> Void

    // Claim results before any application callback can delay cancellation of their timeouts.
    func prepare() -> () -> Void {
        let completion = takeCompletion()
        return { callback(completion) }
    }
}

internal final class FlagsRepository {
    let clientName: String
    private let stateManager = FlagsStateManager()
    private let firstFlags = FirstFlagsCallbacks()
    private let requestDiagnostics = FlagsRequestDiagnostics()

    private let flagAssignmentsFetcher: any FlagAssignmentsFetching
    private let dateProvider: any DateProvider
    private let featureScope: any FeatureScope
    private let flagSelection: CanonicalFlagSelection?
    private let readTimeout: TimeInterval
    private let cachePersistenceQueue = DispatchQueue(
        label: "com.datadoghq.ios-sdk-flags-cache-persistence",
        autoreleaseFrequency: .workItem,
        target: .global(qos: .utility)
    )
    private let initializationTimeout: TimeInterval?
    /// `Flags.Configuration.expireAfter`, normalized by `FlagsAgeLimits`. `nil` is no limit.
    private let expireAfter: TimeInterval?
    /// `Flags.Configuration.staleAfter`, normalized by `FlagsAgeLimits`. `nil` is no limit.
    private let staleAfter: TimeInterval?
    private var hasAgeLimit: Bool { expireAfter != nil || staleAfter != nil }
    /// Seconds. Positive: reuse stored flags for the same context until they reach this age.
    private let refetchAfter: TimeInterval
    /// Part of the storage scope: flags fetched from another endpoint are not reused.
    private let customFlagsEndpoint: URL?
    /// The monotonic clock for the age limit. Only a request start, an install, the age timer and a device clock
    /// change read it;
    /// evaluations never do. Tests inject it.
    private let uptime: () -> TimeInterval
    private let scheduleInitializationTimeout: FlagsInitializationTimeoutScheduler
    private let scheduleExpirationCheck: FlagsInitializationTimeoutScheduler
    private let experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode
    private let notificationCenter: NotificationCenter
    private var clockChangeObserver: (any NSObjectProtocol)?

    @ReadWriteLock
    private var repositoryState = RepositoryState()

    struct CachedFlagsData {
        enum LookupResult: Equatable {
            case resolved(FlagAssignment?)
            /// The response served the key, but its assignment cannot be parsed.
            case unparsed
            case missingHash
        }

        static let lookupCacheLimit = 1_024
        let data: FlagsData
        // Swift String equality treats canonically equivalent Unicode sequences as equal.
        private(set) var lookupKeys: [Data: String] = [:]

        func cachedAssignment(for key: String, supportsObfuscation: Bool) -> LookupResult {
            guard data.obfuscation != nil else {
                if let assignment = plaintextAssignment(for: key) {
                    return .resolved(assignment)
                }
                return data.unparsedFlagKeys.contains { $0.utf8.elementsEqual(key.utf8) } ? .unparsed : .resolved(nil)
            }
            guard supportsObfuscation else {
                return .resolved(nil)
            }
            guard let lookupKey = lookupKeys[Data(key.utf8)] else {
                return .missingHash
            }
            if let assignment = data.flags[lookupKey] {
                return .resolved(assignment)
            }
            return data.unparsedFlagKeys.contains(lookupKey) ? .unparsed : .resolved(nil)
        }

        mutating func flagAssignment(for key: String) -> FlagAssignment? {
            guard let obfuscation = data.obfuscation else {
                return plaintextAssignment(for: key)
            }
            let keyBytes = Data(key.utf8)
            if let lookupKey = lookupKeys[keyBytes] {
                return data.flags[lookupKey]
            }
            let lookupKey = obfuscation.lookupKey(for: key)
            if lookupKeys.count >= Self.lookupCacheLimit { lookupKeys.removeAll(keepingCapacity: true) }
            lookupKeys[keyBytes] = lookupKey
            return data.flags[lookupKey]
        }

        /// Plaintext keys match byte for byte, like encoded keys. A `String` dictionary lookup alone would also
        /// return the assignment of a canonically equivalent spelling.
        private func plaintextAssignment(for key: String) -> FlagAssignment? {
            if let index = data.flags.index(forKey: key), data.flags[index].key.utf8.elementsEqual(key.utf8) {
                return data.flags[index].value
            }
            return data.keySpellings.first { $0.key.utf8.elementsEqual(key.utf8) }?.assignment
        }
    }

    /// Synchronizes assignments, request supersession, and disk-read lifecycle. Client-state transitions
    /// acquire this lock before the state-manager lock; listeners and completions run after unlocking.
    private struct RepositoryState {
        var experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled
        var requestedOptOut: ExperimentationOptOut?
        var hasInvalidContext = false
        /// A usable token or explicit authorization rejection requires assignments to match the requested subject.
        /// The boundary survives failures until an eligible fallback or fresh response is installed.
        var assignmentSubjectIsolationRequired = false
        /// Tokens can change without changing the sanitized targeting context. Once authorization
        /// is observed, only the latest request may install assignments, even after recovery.
        var hasObservedAssignmentAuthorization = false
        var telemetry = SubjectTelemetryPolicy()
        var activeFlagsData: CachedFlagsData?
        var flagsData: FlagsData? {
            get { activeFlagsData?.data }
            // Replace assignments and lookup hashes together under the repository lock.
            set {
                activeFlagsData = newValue.map { CachedFlagsData(data: $0) }
                telemetry.install(newValue?.context)
            }
        }
        var cachedFlagsData: FlagsData?
        /// The storage scope of the current SDK context. `nil` until the context is known: then nothing is reused.
        var storageScope: String?
        /// The served flags reached `expireAfter`. A failed refresh then reports `.flagsExpired`, and the
        /// warning is logged once. A successful install or reset clears it.
        var hasExpiredFlags = false
        /// The context of the flags that reached `expireAfter`. A failure for another context reports its own error.
        var expiredContext: FlagsEvaluationContext?
        /// The context of a cache that was already past `expireAfter` when it loaded. The client never served it, so
        /// an evaluation for another context does not report its expiration.
        var unservedExpiredContext: FlagsEvaluationContext?
        var cancelExpirationCheck: FlagsInitializationTimeoutCancellation?
        /// The deadline of the scheduled age timer.
        var expirationCheckDeadline: TimeInterval?
        /// The served flags reached `staleAfter`. The debug log is written once for each episode. A successful install
        /// of flags younger than `staleAfter`, or a reset, clears it.
        var hasStaleFlags = false
        /// The `staleDeadline` of the flags that the monotonic clock found past `staleAfter`. Reads compare it with the
        /// served flags, so the reason `STALE` does not depend on the wall clock alone.
        var reachedStaleDeadline: TimeInterval?
        var cancelStaleCheck: FlagsInitializationTimeoutCancellation?
        /// The deadline of the scheduled `staleAfter` timer.
        var staleCheckDeadline: TimeInterval?
        // A missing or delayed context must not expose encoded assignments to legacy bridges.
        var supportsFlagKeyObfuscation = false

        var readableFlagsData: FlagsData? {
            guard let data = flagsData, data.obfuscation == nil || supportsFlagKeyObfuscation else {
                return nil
            }
            if experimentationOptOutMode != .disabled {
                guard !hasInvalidContext,
                      latestRequestedContext == data.context,
                      requestedOptOut == data.experimentationOptOutPolicy else { return nil }
            } else if data.experimentationOptOutPolicy != nil {
                return nil
            }
            if assignmentSubjectIsolationRequired {
                guard let requestedContext = latestRequestedContext,
                      data.context.targetingKey.utf8.elementsEqual(requestedContext.targetingKey.utf8) else { return nil }
            }
            return data
        }
        /// Advances on accepted fetches and reset; zero means the initial disk read can still apply.
        var flagsDataVersion: UInt64 = 0
        /// Advances on every context request and reset, even when assignments have not changed.
        var contextUpdateID: UInt64 = 0
        var hasStartedEvaluationContextRequest = false
        var latestRequestedContext: FlagsEvaluationContext?
        var pendingDiskReadCallbacks: [PendingCacheReadCallback] = []
        var initialFlagsDataGroup: DispatchGroup? = {
            let group = DispatchGroup()
            group.enter()
            return group
        }()

        var shouldWaitForFlagsDataRead: Bool {
            initialFlagsDataGroup != nil
        }

        mutating func applyInitialFlagsData(_ data: FlagsData?) -> [PendingCacheReadCallback] {
            // A successful fetch or reset supersedes both active and fallback data from disk.
            if flagsDataVersion == 0 {
                cachedFlagsData = data

                let isInitialReadStillAuthoritative = !hasStartedEvaluationContextRequest
                let isReconcilingSameContext = data.map { data in
                    latestRequestedContext.map {
                        isEligible(data, for: $0, allowingSameSubject: assignmentSubjectIsolationRequired)
                    } ?? false
                } ?? false

                if isInitialReadStillAuthoritative || isReconcilingSameContext {
                    flagsData = data
                }
            }

            return finishWaitingForInitialFlagsData()
        }

        mutating func finishWaitingForInitialFlagsData() -> [PendingCacheReadCallback] {
            // Leave only once, waking all getters even if a late disk read follows a fetch or reset.
            initialFlagsDataGroup?.leave()
            initialFlagsDataGroup = nil
            let callbacks = pendingDiskReadCallbacks
            pendingDiskReadCallbacks = []
            return callbacks
        }

        func flagsData(matching context: FlagsEvaluationContext, allowingSameSubject: Bool = false) -> FlagsData? {
            if let data = flagsData, isEligible(data, for: context, allowingSameSubject: allowingSameSubject) {
                return data
            }
            if let data = cachedFlagsData, isEligible(data, for: context, allowingSameSubject: allowingSameSubject) {
                return data
            }
            return nil
        }

        private func isEligible(
            _ data: FlagsData,
            for context: FlagsEvaluationContext,
            allowingSameSubject: Bool
        ) -> Bool {
            guard data.experimentationOptOutPolicy == requestedOptOut else {
                return false
            }
            if allowingSameSubject {
                // Subject identities are opaque: Swift's canonical Unicode equivalence must not
                // merge distinct targeting keys accepted by the assignment service.
                guard data.context.targetingKey.utf8.elementsEqual(context.targetingKey.utf8) else {
                    return false
                }
                return experimentationOptOutMode == .disabled || data.context == context
            }
            return data.context == context
        }
    }

    init(
        clientName: String,
        flagAssignmentsFetcher: any FlagAssignmentsFetching,
        dateProvider: any DateProvider,
        featureScope: any FeatureScope,
        flagSelection: CanonicalFlagSelection?,
        readTimeout: TimeInterval = 0.1,
        initializationTimeout: TimeInterval? = Flags.Configuration.defaultInitializationTimeout,
        staleAfter: TimeInterval? = nil,
        expireAfter: TimeInterval? = nil,
        refetchAfter: TimeInterval = 0,
        customFlagsEndpoint: URL? = nil,
        uptime: @escaping () -> TimeInterval = FlagsMonotonicClock.now,
        scheduleInitializationTimeout: FlagsInitializationTimeoutScheduler? = nil,
        experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled,
        scheduleExpirationCheck: FlagsInitializationTimeoutScheduler? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.clientName = clientName
        self.flagAssignmentsFetcher = flagAssignmentsFetcher
        self.dateProvider = dateProvider
        self.featureScope = featureScope
        self.flagSelection = flagSelection
        self.readTimeout = readTimeout
        self.initializationTimeout = initializationTimeout
        let ageLimits = FlagsAgeLimits(staleAfter: staleAfter, expireAfter: expireAfter)
        self.staleAfter = ageLimits.staleAfter
        self.expireAfter = ageLimits.expireAfter
        self.refetchAfter = refetchAfter > 0 ? refetchAfter : 0
        self.customFlagsEndpoint = customFlagsEndpoint
        self.uptime = uptime
        self.experimentationOptOutMode = experimentationOptOutMode
        self.notificationCenter = notificationCenter
        self.repositoryState = RepositoryState(experimentationOptOutMode: experimentationOptOutMode)
        self.scheduleInitializationTimeout = scheduleInitializationTimeout ?? Self.scheduleInitializationTimeout
        self.scheduleExpirationCheck = scheduleExpirationCheck ?? { delay, work in
            // Two deadlines wake the check: `DispatchTime` does not count device sleep, and the wall deadline does.
            // The check itself decides from the monotonic clock, so an early wake changes nothing.
            let uptimeWork = DispatchWorkItem(block: work)
            let wallWork = DispatchWorkItem(block: work)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: Self.initializationTimeoutDeadline(after: delay), execute: uptimeWork)
            DispatchQueue.global(qos: .utility).asyncAfter(wallDeadline: .now() + delay, execute: wallWork)
            return {
                uptimeWork.cancel()
                wallWork.cancel()
            }
        }
        featureScope.context { [weak self] context in
            guard let self else {
                return
            }
            var publish: (() -> Void)?
            let storageScope = Self.storageScope(of: context, customFlagsEndpoint: self.customFlagsEndpoint)
            self._repositoryState.mutate { state in
                state.storageScope = storageScope
                state.supportsFlagKeyObfuscation = FlagKeyObfuscation.isSupported(source: context.source)
                if let data = state.readableFlagsData, self.canServe(data) {
                    publish = self.firstFlags.reserve(keys: data.allFlagKeys)
                }
            }
            Self.publishFirstFlags(publish)
        }
        readState()
        if hasAgeLimit {
            // A device clock change moves the wall deadline of the age timers. After a clock set back, the device
            // can then sleep past a limit while neither deadline is due, so re-arm the timers from the monotonic clock.
            clockChangeObserver = notificationCenter.addObserver(
                forName: .NSSystemClockDidChange,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                guard let self else {
                    return
                }
                let state = self.repositoryState
                if let deadline = state.expirationCheckDeadline {
                    self.applyExpirationDeadline(deadline)
                }
                if let deadline = state.staleCheckDeadline {
                    self.applyStaleDeadline(deadline)
                }
            }
        }
    }

    deinit {
        firstFlags.invalidate()
        repositoryState.cancelExpirationCheck?()
        repositoryState.cancelStaleCheck?()
        clockChangeObserver.map(notificationCenter.removeObserver)
    }

    private static func scheduleInitializationTimeout(
        _ timeout: TimeInterval,
        _ action: @escaping () -> Void
    ) -> FlagsInitializationTimeoutCancellation {
        let workItem = DispatchWorkItem(block: action)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: initializationTimeoutDeadline(after: timeout),
            execute: workItem
        )
        return { workItem.cancel() }
    }

    internal static func initializationTimeoutDeadline(
        after timeout: TimeInterval,
        from start: DispatchTime = .now()
    ) -> DispatchTime {
        guard timeout.isFinite, timeout > 0 else {
            return start
        }
        let maximumSeconds = TimeInterval(UInt64.max - start.uptimeNanoseconds) / TimeInterval(NSEC_PER_SEC)
        return timeout < maximumSeconds ? start + timeout : DispatchTime(uptimeNanoseconds: UInt64.max)
    }

    private func makeInitializationCompletion(
        _ completion: @escaping (Result<Void, FlagsError>) -> Void,
        context: FlagsEvaluationContext,
        contextUpdateID: UInt64
    ) -> InitializationCompletion? {
        guard let initializationTimeout,
              initializationTimeout.isFinite,
              initializationTimeout > 0 else {
            return nil
        }

        let initializationCompletion = InitializationCompletion(completion: completion)
        let cancelTimeout = scheduleInitializationTimeout(initializationTimeout) { [weak self, initializationCompletion] in
            guard let completion = initializationCompletion.take() else {
                return
            }
            guard let self else {
                completion(.failure(.clientNotInitialized))
                return
            }
            var notifyListeners: (() -> Void)?
            var logExpired = false
            self._repositoryState.mutate { state in
                guard contextUpdateID == state.contextUpdateID else {
                    return
                }
                // The timeout can run before the age timer. Flags past their monotonic deadline retire here, as the
                // timer would retire them, also when the device clock was set back.
                if let data = state.flagsData, self.isPastExpirationDeadline(data) {
                    let retirement = self.retireFlagsData(in: &state)
                    notifyListeners = retirement.notify
                    logExpired = retirement.log
                    return
                }
                let hasEligibleAssignments = self.canServe(state.readableFlagsData) && (
                    state.assignmentSubjectIsolationRequired
                        ? state.readableFlagsData != nil
                        : state.readableFlagsData?.context == context
                )
                let timeoutState: FlagsClientState = hasEligibleAssignments ? .stale : .error
                notifyListeners = self.stateManager.updateStateWithoutNotifying(
                    timeoutState,
                    unlessCurrentStateIs: [.ready, .stale]
                )
            }
            if logExpired {
                Self.logFlagsExpired()
            }
            completion(.failure(.initializationTimedOut))
            notifyListeners?()
        }
        initializationCompletion.armTimeoutCancellation(cancelTimeout)
        return initializationCompletion
    }

    /// The wall-clock check of reads. Reads never read the monotonic clock: the age timer retires flags that the
    /// monotonic clock expires, and a device clock set back can only delay this check. The age counts from the
    /// request start.
    private func canServe(_ data: FlagsData?, at now: Date? = nil) -> Bool {
        guard let expireAfter, let data else {
            return true
        }
        // A limit of 0 serves nothing, also when a device clock set back gives the flags a negative age.
        return expireAfter > 0 && (now ?? dateProvider.now).timeIntervalSince(data.date) < expireAfter
    }

    /// The check of installs and failed refreshes, which can read the monotonic clock.
    private func isPastExpirationDeadline(_ data: FlagsData) -> Bool {
        guard let deadline = data.expirationDeadline else {
            return false
        }
        return uptime() >= deadline
    }

    /// Reserves the first-flags notification for flags that a context update installs. Flags past `expireAfter`
    /// whose age timer has not run yet do not use up the one-time notification.
    private func reserveFirstFlags(for data: FlagsData?) -> (() -> Void)? {
        guard let data, canServe(data), !isPastExpirationDeadline(data) else {
            return nil
        }
        return firstFlags.reserve(keys: data.allFlagKeys)
    }

    /// Drops the served flags past `expireAfter`, so no later context can select them, and moves the client to `error`.
    /// Call it under the repository lock: a fresh install under the same lock replaces `flagsData`, so this never
    /// retires fresh flags. Returns the listener notification and whether to log the warning.
    private func retireFlagsData(in state: inout RepositoryState) -> (notify: (() -> Void)?, log: Bool) {
        let retired = state.flagsData
        // The subject's evaluation telemetry opt-out outlives its assignments.
        retired.map { state.telemetry.keepUntilRequest($0.context) }
        state.flagsData = nil
        if let retired, state.cachedFlagsData?.expirationDeadline == retired.expirationDeadline,
           state.cachedFlagsData?.date == retired.date {
            state.cachedFlagsData = nil
        }
        let log = !state.hasExpiredFlags
        state.hasExpiredFlags = true
        state.expiredContext = retired?.context
        state.unservedExpiredContext = nil
        state.cancelExpirationCheck?()
        state.cancelExpirationCheck = nil
        state.expirationCheckDeadline = nil
        cancelStaleCheck(in: &state)
        // Before any context update, the client stays `notReady` and serves defaults.
        let notify = stateManager.updateStateWithoutNotifying(.error, unlessCurrentStateIs: [.notReady])
        return (notify, log)
    }

    private static func logFlagsExpired() {
        DD.logger.warn(
            "Flags reached `expireAfter` from their request. The client serves defaults until a new response arrives."
        )
    }

    /// The read-time rule: a stored retirement (no flags) first, then the wall-clock check. No monotonic read.
    private func applyExpiration() {
        guard expireAfter != nil,
              let data = repositoryState.flagsData,
              !canServe(data) else {
            return
        }
        var result: (notify: (() -> Void)?, log: Bool) = (nil, false)
        _repositoryState.mutate { state in
            guard let data = state.flagsData, !canServe(data) else {
                return
            }
            result = retireFlagsData(in: &state)
        }
        if result.log {
            Self.logFlagsExpired()
        }
        result.notify?()
    }

    /// The timer rule: the monotonic time decides. A wall clock that says time is left does not delay it.
    private func applyExpirationDeadline(_ deadline: TimeInterval) {
        var result: (notify: (() -> Void)?, log: Bool) = (nil, false)
        _repositoryState.mutate { state in
            let servesDeadline = state.flagsData?.expirationDeadline == deadline
            let cachesDeadline = state.cachedFlagsData?.expirationDeadline == deadline
            guard servesDeadline || cachesDeadline else {
                // A newer install or a reset replaced these flags.
                return
            }
            let remaining = deadline - uptime()
            guard remaining <= 0 else {
                scheduleExpirationCheck(at: deadline, remaining: remaining, in: &state)
                return
            }
            if servesDeadline {
                result = retireFlagsData(in: &state)
            } else {
                state.cachedFlagsData = nil
            }
        }
        if result.log {
            Self.logFlagsExpired()
        }
        result.notify?()
    }

    /// Replaces the age timer. Call it under the repository lock, so an older install cannot replace a newer timer.
    private func scheduleExpirationCheck(at deadline: TimeInterval, remaining: TimeInterval, in state: inout RepositoryState) {
        state.cancelExpirationCheck?()
        state.cancelExpirationCheck = nil
        state.expirationCheckDeadline = nil
        guard deadline.isFinite else {
            return
        }
        state.expirationCheckDeadline = deadline
        state.cancelExpirationCheck = scheduleExpirationCheck(max(0, remaining)) { [weak self] in
            self?.applyExpirationDeadline(deadline)
        }
    }

    static let staleReason = "STALE"

    static let refetchAfterReuseMessage =
        "Flags: stored flags for this context are younger than `refetchAfter`. The client uses them and sends no request."

    private static func logFlagsStale() {
        DD.logger.debug("Flags reached `staleAfter`. The client serves them with reason STALE until a new response arrives.")
    }

    /// The read-time rule of `staleAfter`: the timer mark first, then the wall-clock check. No monotonic read.
    private func isStale(_ data: FlagsData, in state: RepositoryState) -> Bool {
        guard let staleAfter else {
            return false
        }
        if let deadline = data.staleDeadline, deadline == state.reachedStaleDeadline {
            return true
        }
        // A limit of 0 marks every value, also when a device clock set back gives the flags a negative age.
        return staleAfter == 0 || dateProvider.now.timeIntervalSince(data.date) >= staleAfter
    }

    /// The check of installs, loads and failed refreshes, which can read the monotonic clock.
    private func isPastStaleDeadline(_ data: FlagsData) -> Bool {
        guard let deadline = data.staleDeadline else {
            return false
        }
        return uptime() >= deadline
    }

    /// Marks the served flags as past `staleAfter`. Call it under the repository lock. Only a `ready` client changes
    /// to `stale`: a `reconciling` client keeps its state, and a `stale` client sends no new event. Returns the listener
    /// notification and whether to log the debug message.
    private func markStale(_ data: FlagsData, in state: inout RepositoryState) -> (notify: (() -> Void)?, log: Bool) {
        state.reachedStaleDeadline = data.staleDeadline
        let log = !state.hasStaleFlags
        state.hasStaleFlags = true
        guard state.flagsData == data, stateManager.currentState == .ready else {
            return (nil, log)
        }
        return (stateManager.updateStateWithoutNotifying(.stale), log)
    }

    /// The read rule: served flags that the wall clock finds past `staleAfter` change a `ready` client to `stale`.
    private func applyStaleness() {
        guard staleAfter != nil else {
            return
        }
        let snapshot = repositoryState
        guard let data = snapshot.flagsData,
              !(snapshot.hasStaleFlags && data.staleDeadline == snapshot.reachedStaleDeadline),
              isStale(data, in: snapshot) else {
            return
        }
        var result: (notify: (() -> Void)?, log: Bool) = (nil, false)
        _repositoryState.mutate { state in
            guard let data = state.flagsData, isStale(data, in: state) else {
                return
            }
            result = markStale(data, in: &state)
        }
        if result.log {
            Self.logFlagsStale()
        }
        result.notify?()
    }

    /// The `staleAfter` timer rule: the monotonic time decides.
    private func applyStaleDeadline(_ deadline: TimeInterval) {
        var result: (notify: (() -> Void)?, log: Bool) = (nil, false)
        _repositoryState.mutate { state in
            let served = state.flagsData.flatMap { $0.staleDeadline == deadline ? $0 : nil }
            let cached = state.cachedFlagsData.flatMap { $0.staleDeadline == deadline ? $0 : nil }
            guard let data = served ?? cached else {
                // A newer install or a reset replaced these flags.
                return
            }
            let remaining = deadline - uptime()
            guard remaining <= 0 else {
                scheduleStaleCheck(at: deadline, remaining: remaining, in: &state)
                return
            }
            state.cancelStaleCheck = nil
            state.staleCheckDeadline = nil
            if served != nil {
                result = markStale(data, in: &state)
            } else {
                // Flags loaded from the cache but not served yet: no state change and no event.
                state.reachedStaleDeadline = deadline
            }
        }
        if result.log {
            Self.logFlagsStale()
        }
        result.notify?()
    }

    /// Replaces the `staleAfter` timer. Call it under the repository lock.
    private func scheduleStaleCheck(at deadline: TimeInterval, remaining: TimeInterval, in state: inout RepositoryState) {
        cancelStaleCheck(in: &state)
        guard deadline.isFinite else {
            return
        }
        state.staleCheckDeadline = deadline
        state.cancelStaleCheck = scheduleExpirationCheck(max(0, remaining)) { [weak self] in
            self?.applyStaleDeadline(deadline)
        }
    }

    private func cancelStaleCheck(in state: inout RepositoryState) {
        state.cancelStaleCheck?()
        state.cancelStaleCheck = nil
        state.staleCheckDeadline = nil
    }

    /// Prepares flags loaded from the local cache. Their age counts from the stored request time. Flags with no
    /// stored time do not decode. A stored time after now (a device clock set back) counts as age 0, so the client
    /// keeps the flags for at most the limit from this load. Returns `nil` for flags already past the limit.
    private func prepareCachedFlagsData(_ data: FlagsData) -> FlagsData? {
        var data = data
        let now = dateProvider.now
        let age = max(0, now.timeIntervalSince(data.date))
        if let staleAfter {
            data.staleDeadline = uptime() + (staleAfter - age)
        }
        guard let expireAfter else {
            return data
        }
        guard age < expireAfter else {
            return nil
        }
        data.expirationDeadline = uptime() + (expireAfter - age)
        return data
    }

    private func readState() {
        // Retain the read lifecycle, not the repository, so the group is balanced even after deallocation.
        featureScope.flagsDataStore.flagsData(forClientNamed: clientName) { [weak self, _repositoryState, weak firstFlags, flagSelection] data in
            // A cache written under another selection holds a different set of flags.
            var cachedData = data?.flagSelection == flagSelection ? data : nil
            if let context = cachedData?.context {
                cachedData?.context = context.extractingAssignmentAuthorization().context
            }
            cachedData?.flags = data?.flags.mapValues { assignment in
                var cachedAssignment = assignment
                cachedAssignment.reason = "CACHED"
                return cachedAssignment
            } ?? [:]
            cachedData?.keySpellings = data?.keySpellings.map { spelling in
                var cachedSpelling = spelling
                cachedSpelling.assignment.reason = "CACHED"
                return cachedSpelling
            } ?? []
            let loadedData = cachedData
            if let self, let data = cachedData {
                cachedData = self.prepareCachedFlagsData(data)
            }
            // Keep the helper alive outside the state lock if repository destruction races this read.
            let firstFlags = firstFlags
            var callbacks: [PendingCacheReadCallback] = []
            var publish: (() -> Void)?
            var log = false
            _repositoryState.mutate { state in
                if state.flagsDataVersion == 0, let loadedData, cachedData == nil {
                    log = !state.hasExpiredFlags
                    state.hasExpiredFlags = true
                    state.expiredContext = loadedData.context
                    state.unservedExpiredContext = loadedData.context
                    // The subject's evaluation telemetry opt-out outlives its assignments.
                    state.telemetry.keepUntilRequest(loadedData.context)
                }
                callbacks = state.applyInitialFlagsData(cachedData)
                if let deadline = cachedData?.expirationDeadline, state.cachedFlagsData?.expirationDeadline == deadline {
                    self?.scheduleExpirationCheck(at: deadline, remaining: deadline - (self?.uptime() ?? 0), in: &state)
                }
                if let self, let deadline = cachedData?.staleDeadline, state.cachedFlagsData?.staleDeadline == deadline {
                    let remaining = deadline - self.uptime()
                    if remaining > 0 {
                        self.scheduleStaleCheck(at: deadline, remaining: remaining, in: &state)
                    } else {
                        // Cached flags past `staleAfter` load with reason `STALE`. The client stays `notReady`.
                        state.reachedStaleDeadline = deadline
                    }
                }
                publish = state.readableFlagsData.flatMap { firstFlags?.reserve(keys: $0.allFlagKeys) }
            }

            if log {
                Self.logFlagsExpired()
            }
            // Pending failures report `.clientNotInitialized` if the repository has been released.
            let pendingCompletions = callbacks.map { $0.prepare() }
            Self.publishFirstFlags(publish)
            Self.executePendingDiskReadCallbacks(pendingCompletions)
            withExtendedLifetime(firstFlags) {}
        }
    }

    /// Publication follows the internal commit, independently of customer state/context callbacks.
    /// Each broadcast remains sequential, but never occupies storage or network completion queues.
    private static func publishFirstFlags(_ publish: (() -> Void)?) {
        guard let publish else {
            return
        }
        DispatchQueue.global(qos: .userInitiated).async(execute: DispatchWorkItem(block: publish))
    }

    private static func executePendingDiskReadCallbacks(_ callbacks: [() -> Void]) {
        // Disk reads can release callbacks on DatadogCore's shared read/write queue.
        // Keep callbacks off that queue and independent of other application completions.
        for callback in callbacks {
            DispatchQueue.global(qos: .utility).async {
                callback()
            }
        }
    }

    /// Blocks until the initial disk read completes or is superseded (up to timeout).
    /// Used by synchronous getters where callers expect cached data if available.
    private func waitForFlagsDataRead() {
        guard let group = repositoryState.initialFlagsDataGroup else {
            return
        }
        _ = group.wait(timeout: .now() + readTimeout)
    }

    /// Runs immediately if the initial read finished or a fetch or reset superseded it.
    /// Otherwise queues the callback until then; queued callbacks run on a global utility queue.
    /// Used on fetch failure so cached flags can be used without delaying the network request.
    private func whenCacheReady(_ callback: PendingCacheReadCallback) {
        var shouldExecuteNow = false
        _repositoryState.mutate { state in
            if state.shouldWaitForFlagsDataRead {
                state.pendingDiskReadCallbacks.append(callback)
            } else {
                shouldExecuteNow = true
            }
        }

        if shouldExecuteNow {
            callback.prepare()()
        }
    }

    /// Calls back once: with `true` when the initial disk read finishes or is superseded,
    /// or with `false` when it takes longer than `timeout`.
    private func whenInitialReadFinishes(within timeout: TimeInterval, _ callback: @escaping (Bool) -> Void) {
        let isCalled = ReadWriteLock(wrappedValue: false)
        let callOnce = { (didRead: Bool) in
            var shouldCall = false
            isCalled.mutate { value in
                shouldCall = !value
                value = true
            }
            if shouldCall {
                callback(didRead)
            }
        }
        whenCacheReady(PendingCacheReadCallback(takeCompletion: { nil }) { _ in callOnce(true) })
        guard !isCalled.wrappedValue else {
            return
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
            callOnce(false)
        }
    }

    /// Stored assignments that `refetchAfter` lets the latest request use instead of a network request.
    private func freshFlagsData(
        in state: RepositoryState,
        for context: FlagsEvaluationContext,
        contextUpdateID: UInt64
    ) -> FlagsData? {
        // After a token request or a rejection, assignments must come from the server.
        guard refetchAfter > 0,
              contextUpdateID == state.contextUpdateID,
              !state.hasInvalidContext,
              !state.assignmentSubjectIsolationRequired,
              let data = state.flagsData(matching: context),
              // Swift `==` merges canonically equivalent targeting keys. The assignment service compares their bytes.
              data.context.targetingKey.utf8.elementsEqual(context.targetingKey.utf8),
              data.obfuscation == nil || state.supportsFlagKeyObfuscation,
              // Snapshots written before the marker may hold assignments downloaded with a token.
              data.assignmentAuthorized == false,
              // An app update can change the client token, env, site or endpoint: then the flags come from the server.
              let storageScope = state.storageScope,
              data.storageScope == storageScope,
              // The age limits still apply, so the reuse window is the smallest of the three.
              canServe(data),
              !isPastExpirationDeadline(data),
              staleAfter == nil || !(isPastStaleDeadline(data) || isStale(data, in: state)) else {
            return nil
        }
        // The age counts from the request start.
        var age = dateProvider.now.timeIntervalSince(data.date)
        // A fetch time in the future (a clock change) does not prove the assignments are young.
        guard age >= 0 else {
            return nil
        }
        // For flags requested in this process, setting the device clock back does not make them younger.
        if let requestUptime = data.requestUptime {
            age = max(age, uptime() - requestUptime)
        }
        return age < refetchAfter ? data : nil
    }

    /// Identifies where flags come from, without storing the client token in plain text.
    static func storageScope(of context: DatadogContext, customFlagsEndpoint: URL?) -> String {
        let parts = ["v1", context.clientToken, context.env, context.site.rawValue, customFlagsEndpoint?.absoluteString ?? ""]
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\n").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func writeState(_ flagsData: FlagsData, version: UInt64) {
        let flagsDataStore = featureScope.flagsDataStore
        let clientName = clientName

        cachePersistenceQueue.async { [weak self] in
            guard self?.repositoryState.flagsDataVersion == version else {
                return
            }

            guard let encodedFlagsData = flagsDataStore.encodeFlagsData(flagsData) else {
                return
            }

            guard self?.repositoryState.flagsDataVersion == version else {
                return
            }

            flagsDataStore.setEncodedFlagsData(encodedFlagsData.data, forClientNamed: clientName, version: encodedFlagsData.version)
        }
    }

    private func applyFailedContextUpdate(
        for context: FlagsEvaluationContext,
        error: FlagsError,
        contextUpdateID: UInt64,
        versionAtStart: UInt64
    ) -> (notify: (() -> Void)?, error: FlagsError) {
        // Only the latest request can select fallback data, unless a success for its
        // context already supplied fresh assignments while it was in flight.
        var notifyListeners: (() -> Void)?
        var publish: (() -> Void)?
        var reportedError = error
        var log = false
        var logStale = false
        _repositoryState.mutate { state in
            guard contextUpdateID == state.contextUpdateID else {
                return
            }
            if state.flagsDataVersion != versionAtStart {
                // A no-token success for the same context can precede the first typed rejection.
                // That rejection still needs to select a stale fallback and publish its state.
                guard case .assignmentAuthorizationFailed = error else {
                    // An older response for this context can be over `expireAfter` while this request is in flight.
                    // The client serves defaults, and the limit stays the cause until a new response arrives.
                    if state.hasExpiredFlags && state.expiredContext == context {
                        reportedError = .flagsExpired
                    }
                    return
                }
            }

            var isAuthorizationRejection = false
            if case .assignmentAuthorizationFailed = error {
                isAuthorizationRejection = true
                state.assignmentSubjectIsolationRequired = true
                state.hasObservedAssignmentAuthorization = true
            }

            let newState: FlagsClientState

            // Only use cached flags if they match the requested context to avoid
            // serving flags from a different user/context.
            let fallback = state.flagsData(matching: context, allowingSameSubject: state.assignmentSubjectIsolationRequired)
            // An expiration that this request observes itself is its cause. An earlier one is the cause only for the
            // context that expired.
            var expiredForRequest = state.hasExpiredFlags
                && (state.expiredContext == nil || state.expiredContext == context)
            if let fallback, !canServe(fallback) || isPastExpirationDeadline(fallback) {
                log = !state.hasExpiredFlags
                state.hasExpiredFlags = true
                state.expiredContext = fallback.context
                state.unservedExpiredContext = nil
                expiredForRequest = true
                // The expired fallback leaves the cache too, so a later context request cannot install it again.
                if state.cachedFlagsData?.expirationDeadline == fallback.expirationDeadline,
                   state.cachedFlagsData?.date == fallback.date {
                    state.cachedFlagsData = nil
                }
            }
            if let matchingFlagsData = fallback,
               canServe(matchingFlagsData),
               !isPastExpirationDeadline(matchingFlagsData),
               matchingFlagsData.obfuscation == nil || state.supportsFlagKeyObfuscation {
                var matchingFlagsData = matchingFlagsData
                if isAuthorizationRejection {
                    // `refetchAfter` must not turn a fallback kept after a rejection into ready assignments.
                    // Only the in-memory copy is marked: a later read from disk can reuse the same flags.
                    if state.cachedFlagsData == matchingFlagsData {
                        state.cachedFlagsData?.assignmentAuthorized = true
                    }
                    matchingFlagsData.assignmentAuthorized = true
                }
                state.flagsData = matchingFlagsData
                // An eligible fallback re-establishes a usable assignment set.
                state.assignmentSubjectIsolationRequired = false
                publish = firstFlags.reserve(keys: matchingFlagsData.allFlagKeys)
                newState = .stale
                // A fallback past `staleAfter` keeps the `stale` state and serves its values with reason `STALE`.
                // Only record it here: the state update below changes the state and notifies the listeners.
                if staleAfter != nil, isPastStaleDeadline(matchingFlagsData) || isStale(matchingFlagsData, in: state) {
                    state.reachedStaleDeadline = matchingFlagsData.staleDeadline
                    logStale = !state.hasStaleFlags
                    state.hasStaleFlags = true
                }
            } else {
                // Drop active flags to prevent cross-context leakage. Keep the fallback cache:
                // it can only be selected by a later request with a matching context.
                state.flagsData = nil
                newState = .error
                // After the age limit retired the flags, the limit stays the cause until a new response arrives.
                // A typed authorization rejection stays visible: the app must renew its token.
                if expiredForRequest && !isAuthorizationRejection {
                    reportedError = .flagsExpired
                }
            }
            notifyListeners = stateManager.updateStateWithoutNotifying(newState)
        }

        if log {
            Self.logFlagsExpired()
        }
        if logStale {
            Self.logFlagsStale()
        }
        Self.publishFirstFlags(publish)
        return (notifyListeners, reportedError)
    }
}

extension FlagsRepository: FlagsRepositoryProtocol {
    var state: FlagsStateObservable { stateManager }

    func onFirstFlags(_ listener: @escaping FlagsClientEventListener) -> any FlagsSubscription {
        firstFlags.register(listener)
    }

    var context: FlagsEvaluationContext? {
        waitForFlagsDataRead()
        applyExpiration()
        applyStaleness()
        guard stateManager.currentState != .error else {
            return nil
        }
        return repositoryState.readableFlagsData?.context
    }

    func flagAssignment(for key: String) -> FlagAssignment? {
        evaluationSnapshot(for: key).assignment
    }

    func evaluationSnapshot(for key: String) -> FlagEvaluationSnapshot {
        waitForFlagsDataRead()
        applyExpiration()
        applyStaleness()
        let hasError = stateManager.currentState == .error
        let snapshot = repositoryState

        func result(from state: RepositoryState, assignment: FlagAssignment?, unparsed: Bool = false) -> FlagEvaluationSnapshot {
            let readable = !hasError && state.readableFlagsData != nil
            let context = readable ? state.flagsData?.context : nil
            let authorizationError = state.assignmentSubjectIsolationRequired && !readable
            // After a context request, a client past `expireAfter` cannot resolve flags, also while a refresh is in
            // flight. Before the first context request, it is not ready.
            let expirationError = !readable && state.hasStartedEvaluationContextRequest && state.hasExpiredFlags
                && (state.unservedExpiredContext == nil || state.unservedExpiredContext == state.latestRequestedContext)
            // Until a context is requested, a pending cache read may still contain an opt-out.
            let isPolicyLoading = state.shouldWaitForFlagsDataRead && state.latestRequestedContext == nil
            let telemetryContext = state.experimentationOptOutMode == .disabled
                ? state.flagsData?.context : (state.latestRequestedContext ?? state.flagsData?.context)
            // Past `staleAfter`, `STALE` replaces the server reason and `CACHED`.
            var servedAssignment = readable ? assignment : nil
            if let data = state.flagsData, servedAssignment != nil, isStale(data, in: state) {
                servedAssignment?.reason = Self.staleReason
            }
            return FlagEvaluationSnapshot(
                context: context,
                assignment: servedAssignment,
                // Unreadable assignments must not discard the stored subject's reporting policy.
                telemetryOptedOut: isPolicyLoading || state.telemetry.isOptedOut(evaluating: telemetryContext),
                observeFullEvaluationData: readable ? (state.flagsData?.observeFullEvaluationData ?? false) : false,
                requestedContext: state.experimentationOptOutMode == .disabled && !authorizationError
                    ? nil : state.latestRequestedContext,
                error: state.hasInvalidContext ? .invalidContext
                    : (authorizationError || expirationError ? .general : (readable && unparsed ? .parseError : nil))
            )
        }

        guard !hasError else {
            return result(from: snapshot, assignment: nil)
        }
        switch snapshot.activeFlagsData?.cachedAssignment(for: key, supportsObfuscation: snapshot.supportsFlagKeyObfuscation) {
        case .resolved(let assignment): return result(from: snapshot, assignment: assignment)
        case .unparsed: return result(from: snapshot, assignment: nil, unparsed: true)
        case nil: return result(from: snapshot, assignment: nil)
        case .missingHash: break
        }

        var resolved = result(from: snapshot, assignment: nil)
        _repositoryState.mutate { state in
            // A refresh or reset can replace the snapshot after the read. Recheck it under the write lock.
            var assignment: FlagAssignment?
            var unparsed = false
            if state.flagsData?.obfuscation == nil || state.supportsFlagKeyObfuscation {
                assignment = state.activeFlagsData?.flagAssignment(for: key)
                // `flagAssignment(for:)` stored the lookup key, so this lookup resolves without hashing again.
                unparsed = assignment == nil
                    && state.activeFlagsData?.cachedAssignment(for: key, supportsObfuscation: true) == .unparsed
            }
            resolved = result(from: state, assignment: assignment, unparsed: unparsed)
        }
        return resolved
    }

    func flagAssignments() -> [String: FlagAssignment]? {
        assignmentsSnapshot()?.flags
    }

    func assignmentsSnapshot() -> FlagsData? {
        waitForFlagsDataRead()
        applyExpiration()
        applyStaleness()
        let state = repositoryState
        guard stateManager.currentState != .error,
              var data = state.readableFlagsData,
              data.obfuscation == nil else {
            return nil
        }
        if isStale(data, in: state) {
            data.flags = data.flags.mapValues { assignment in
                var assignment = assignment
                assignment.reason = Self.staleReason
                return assignment
            }
        }
        return data
    }

    func setEvaluationContext(
        _ context: FlagsEvaluationContext,
        completion: @escaping (Result<Void, FlagsError>) -> Void
    ) {
        let authorization = context.extractingAssignmentAuthorization()
        let context = authorization.context
        if authorization.shouldWarn {
            DD.logger.warn(AssignmentAuthorization.unusableTokenWarning)
        }
        let parsedPolicy = Result { try context.experimentationOptOut(mode: experimentationOptOutMode) }
        let policy = try? parsedPolicy.get()
        let invalidContext = if case .failure = parsedPolicy { true } else { false }
        var contextUpdateID: UInt64 = 0
        var versionAtStart: UInt64 = 0
        var isFirstContextUpdate = false
        var notifyReconciling: (() -> Void)?
        var publish: (() -> Void)?
        // Request registration, assignments, and client state use the same synchronization boundary.
        // Listener delivery and public completions must remain outside this lock.
        _repositoryState.mutate { state in
            state.telemetry.begin(context, installed: state.flagsData?.context)
            state.contextUpdateID += 1
            contextUpdateID = state.contextUpdateID
            versionAtStart = state.flagsDataVersion
            isFirstContextUpdate = !state.hasStartedEvaluationContextRequest
            // The first call consumes the initialization timeout even when it sends no request.
            state.hasStartedEvaluationContextRequest = true
            state.latestRequestedContext = context
            state.requestedOptOut = policy
            state.hasInvalidContext = invalidContext
            state.hasObservedAssignmentAuthorization = state.hasObservedAssignmentAuthorization || authorization.token != nil
            state.assignmentSubjectIsolationRequired = state.assignmentSubjectIsolationRequired || authorization.token != nil
            if invalidContext {
                // An invalid context still takes a sequence number, as it did before requests could be skipped.
                _ = requestDiagnostics.accept()
                // Retain the last successful snapshot for a later valid context or offline restart.
                state.telemetry.finish(context.targetingKey, installed: state.flagsData?.context)
                notifyReconciling = stateManager.updateStateWithoutNotifying(.error)
                return
            }
            // Once authorization isolation is active, immediately install only an eligible retained
            // subject. This lets a return to that subject recover during the network request while
            // keeping another subject's assignments unreadable.
            if state.assignmentSubjectIsolationRequired {
                state.flagsData = state.flagsData(matching: context, allowingSameSubject: true)
                publish = reserveFirstFlags(for: state.readableFlagsData)
            } else if state.flagsDataVersion == 0 {
                // Apply the same context check whether the initial disk read wins or loses the race.
                state.flagsData = state.flagsData(
                    matching: context,
                    allowingSameSubject: false
                )
                publish = reserveFirstFlags(for: state.readableFlagsData)
            }
            notifyReconciling = stateManager.updateStateWithoutNotifying(.reconciling)
        }
        Self.publishFirstFlags(publish)
        notifyReconciling?()
        guard !invalidContext else {
            // Keep validation completions off the caller's stack, consistent with fetch completions.
            DispatchQueue.global(qos: .utility).async { completion(.failure(.invalidContext)) }
            return
        }
        let initializationCompletion = isFirstContextUpdate
            ? makeInitializationCompletion(completion, context: context, contextUpdateID: contextUpdateID)
            : nil
        let takeCompletion = {
            initializationCompletion?.take()
                ?? (initializationCompletion == nil ? completion : nil)
        }
        let claimCompletion = { () -> (InitializationCompletion.Completion?, cancelTimeout: () -> Void) in
            initializationCompletion?.claim() ?? (completion, {})
        }
        func complete(
            _ result: Result<Void, FlagsError>,
            notifyListeners: (() -> Void)?,
            completion operationCompletion: InitializationCompletion.Completion?,
            pendingCompletions: [() -> Void] = []
        ) {
            guard let notifyListeners else {
                operationCompletion?(result)
                return
            }

            // Publish state before completion: dd-openfeature-provider-swift reads `currentState`
            // in its failure callback to detect stale assignments. With an initialization timeout,
            // a completion still owned by this helper must also run before listeners.
            Self.executePendingDiskReadCallbacks(pendingCompletions)
            if initializationCompletion != nil {
                operationCompletion?(result)
            }
            notifyListeners()
            if initializationCompletion == nil {
                operationCompletion?(result)
            }
        }

        let assignmentToken = authorization.token
        let flagAssignmentsFetcher = flagAssignmentsFetcher
        let requestDiagnostics = requestDiagnostics
        let repositoryLock = _repositoryState
        // The age limits and `refetchAfter` count from the request start, on the wall clock and on the monotonic clock.
        // Without them, the stored time stays the install time.
        let countsAgeFromRequest = hasAgeLimit || refetchAfter > 0
        func requestFlagAssignments(takeCompletion: @escaping () -> InitializationCompletion.Completion?) {
            // Only a sent request takes a sequence number, so a reuse does not use up `trigger: initialization`.
            var diagnostics: FlagsRequestDiagnostics.Snapshot?
            repositoryLock.mutate { _ in diagnostics = requestDiagnostics.accept() }
            let requestDate = countsAgeFromRequest ? dateProvider.now : nil
            let requestUptime = countsAgeFromRequest ? uptime() : nil
            flagAssignmentsFetcher.flagAssignments(
                for: context,
                experimentationOptOut: policy,
                diagnostics: diagnostics,
                assignmentToken: assignmentToken
            ) { [weak self] result in
                guard let self else {
                    complete(.failure(.clientNotInitialized), notifyListeners: nil, completion: takeCompletion())
                    return
                }

                // A public initialization timeout does not terminate this request.
                defer {
                    self._repositoryState.mutate { state in
                        state.telemetry.finish(context.targetingKey, installed: state.flagsData?.context)
                    }
                }

                let validated = result.flatMap { response -> Result<FlagAssignmentsResponse, FlagsError> in
                    ExperimentationOptOut.accepts(response, for: policy) ? .success(response) : .failure(.invalidResponse)
                }
                switch validated {
                case .success(let response):
                    // Claim success before processing assignments or publishing ready can race the timeout.
                    let operationCompletion = takeCompletion()
                    var flagsData = FlagsData(
                        flags: response.flags,
                        context: context,
                        date: requestDate ?? self.dateProvider.now,
                        obfuscation: response.obfuscation,
                        flagSelection: self.flagSelection,
                        experimentationOptOutPolicy: policy,
                        observeFullEvaluationData: response.observeFullEvaluationData,
                        keySpellings: response.keySpellings,
                        unparsedFlagKeys: response.unparsedFlagKeys,
                        assignmentAuthorized: assignmentToken != nil
                    )
                    flagsData.requestUptime = requestUptime
                    var versionAfterSuccess: UInt64?
                    var isExpired = false
                    var logExpiration = false
                    var logStale = false
                    var isServingRequestedContext = false
                    var callbacks: [PendingCacheReadCallback] = []
                    var notifyListeners: (() -> Void)?
                    var publish: (() -> Void)?
                    self._repositoryState.mutate { state in
                        // Accept an older success for the current context only if no success or reset
                        // superseded its starting version. The latest request's success always applies.
                        let isLatestRequest = contextUpdateID == state.contextUpdateID
                        let isFreshForLatestContext = state.latestRequestedContext == context
                            && state.flagsDataVersion == versionAtStart
                        guard isLatestRequest || (!state.hasObservedAssignmentAuthorization && isFreshForLatestContext) else {
                            // A newer success for the same context and policy still satisfies this request.
                            isServingRequestedContext = state.readableFlagsData?.context == context
                            return
                        }
                        if let expireAfter = self.expireAfter, let requestUptime {
                            // Decide under the lock that installs the flags, from the monotonic time since the request.
                            let deadline = requestUptime + expireAfter
                            let remaining = deadline - self.uptime()
                            guard remaining > 0 else {
                                // The response is already over `expireAfter`, for example with a limit of 0.
                                isExpired = true
                                logExpiration = !state.hasExpiredFlags
                                state.flagsData = nil
                                // The cached flags leave too, and the timer that would retire them stops here. A startup cache
                                // that loaded during this request with a stored time after now can still pass both age checks.
                                state.cachedFlagsData = nil
                                state.hasExpiredFlags = true
                                state.expiredContext = context
                                state.unservedExpiredContext = nil
                                state.cancelExpirationCheck?()
                                state.cancelExpirationCheck = nil
                                state.expirationCheckDeadline = nil
                                // The rejection supersedes a pending startup cache read, as a success does. The client
                                // serves defaults until a new response arrives.
                                state.flagsDataVersion += 1
                                callbacks = state.finishWaitingForInitialFlagsData()
                                notifyListeners = self.stateManager.updateStateWithoutNotifying(.error)
                                return
                            }
                            flagsData.expirationDeadline = deadline
                            self.scheduleExpirationCheck(at: deadline, remaining: remaining, in: &state)
                        }
                        // A response in the `staleAfter` window installs, caches and succeeds, with the state `stale`.
                        var installedState: FlagsClientState = .ready
                        state.hasStaleFlags = false
                        state.reachedStaleDeadline = nil
                        if let staleAfter = self.staleAfter, let requestUptime {
                            let staleDeadline = requestUptime + staleAfter
                            flagsData.staleDeadline = staleDeadline
                            let staleRemaining = staleDeadline - self.uptime()
                            if staleRemaining > 0 {
                                self.scheduleStaleCheck(at: staleDeadline, remaining: staleRemaining, in: &state)
                            } else {
                                self.cancelStaleCheck(in: &state)
                                state.reachedStaleDeadline = staleDeadline
                                state.hasStaleFlags = true
                                logStale = true
                                installedState = .stale
                            }
                        }
                        state.hasExpiredFlags = false
                        state.expiredContext = nil
                        state.unservedExpiredContext = nil
                        flagsData.storageScope = state.storageScope
                        state.flagsData = flagsData
                        state.assignmentSubjectIsolationRequired = false
                        publish = state.readableFlagsData.flatMap { self.firstFlags.reserve(keys: $0.allFlagKeys) }
                        state.cachedFlagsData = flagsData
                        state.flagsDataVersion += 1
                        versionAfterSuccess = state.flagsDataVersion
                        callbacks = state.finishWaitingForInitialFlagsData()
                        notifyListeners = self.stateManager.updateStateWithoutNotifying(installedState)
                    }
                    if logExpiration {
                        Self.logFlagsExpired()
                    }
                    if logStale {
                        Self.logFlagsStale()
                    }
                    if isExpired {
                        // Release the requests that waited for the startup cache read, even when the state does not change.
                        Self.executePendingDiskReadCallbacks(callbacks.map { $0.prepare() })
                        complete(.failure(.flagsExpired), notifyListeners: notifyListeners, completion: operationCompletion)
                        return
                    }
                    guard let versionAfterSuccess else {
                        let result: Result<Void, FlagsError> = self.experimentationOptOutMode == .disabled || isServingRequestedContext
                            ? .success(()) : .failure(.invalidResponse)
                        complete(result, notifyListeners: nil, completion: operationCompletion)
                        return
                    }
                    let pendingCompletions = callbacks.map { $0.prepare() }
                    Self.publishFirstFlags(publish)
                    self.writeState(flagsData, version: versionAfterSuccess)
                    complete(
                        .success(()),
                        notifyListeners: notifyListeners,
                        completion: operationCompletion,
                        pendingCompletions: pendingCompletions
                    )
                case .failure(let error):
                    if case .assignmentAuthorizationFailed = error {
                        // Establish the subject boundary as soon as the rejection is known, even if
                        // fallback selection is waiting for the initial disk read to complete.
                        self._repositoryState.mutate { state in
                            guard contextUpdateID == state.contextUpdateID else {
                                return
                            }
                            state.assignmentSubjectIsolationRequired = true
                            state.hasObservedAssignmentAuthorization = true
                        }
                    }
                    self.whenCacheReady(PendingCacheReadCallback(takeCompletion: takeCompletion) { [weak self] operationCompletion in
                        guard let self else {
                            complete(.failure(.clientNotInitialized), notifyListeners: nil, completion: operationCompletion)
                            return
                        }

                        let failure = self.applyFailedContextUpdate(
                            for: context,
                            error: error,
                            contextUpdateID: contextUpdateID,
                            versionAtStart: versionAtStart
                        )
                        complete(.failure(failure.error), notifyListeners: failure.notify, completion: operationCompletion)
                    })
                }
            }
        }

        // A request with an assignment token, or an active subject boundary, always goes to the server.
        guard refetchAfter > 0, assignmentToken == nil, !repositoryState.assignmentSubjectIsolationRequired else {
            requestFlagAssignments(takeCompletion: takeCompletion)
            return
        }
        // A slow disk cache must not hold back the request.
        whenInitialReadFinishes(within: readTimeout) { [weak self] didRead in
            guard let self else {
                complete(.failure(.clientNotInitialized), notifyListeners: nil, completion: takeCompletion())
                return
            }
            var isSuperseded = false
            var isServingRequestedContext = false
            var operationCompletion: InitializationCompletion.Completion?
            var cancelTimeout: () -> Void = {}
            var notifyListeners: (() -> Void)?
            var publish: (() -> Void)?
            self._repositoryState.mutate { state in
                // A newer request or a reset replaced this one while it waited: like a superseded response,
                // it sends no request.
                // With an opt-out mode, a newer call for the same context may still need this response.
                if contextUpdateID != state.contextUpdateID,
                   self.experimentationOptOutMode == .disabled || state.latestRequestedContext != context {
                    isSuperseded = true
                    isServingRequestedContext = state.readableFlagsData?.context == context
                    state.telemetry.finish(context.targetingKey, installed: state.flagsData?.context)
                    return
                }
                guard didRead, let data = self.freshFlagsData(in: state, for: context, contextUpdateID: contextUpdateID) else {
                    return
                }
                // Claim the completion only for a hit, so a miss keeps the initialization timeout armed.
                (operationCompletion, cancelTimeout) = claimCompletion()
                // The flags are under both age limits: clear the age state as a fresh install does, and keep their timers.
                state.hasExpiredFlags = false
                state.expiredContext = nil
                state.unservedExpiredContext = nil
                state.hasStaleFlags = false
                state.reachedStaleDeadline = nil
                if let deadline = data.expirationDeadline {
                    self.scheduleExpirationCheck(at: deadline, remaining: deadline - self.uptime(), in: &state)
                }
                if let deadline = data.staleDeadline {
                    self.scheduleStaleCheck(at: deadline, remaining: deadline - self.uptime(), in: &state)
                }
                state.flagsData = data
                state.telemetry.finish(context.targetingKey, installed: data.context)
                publish = self.reserveFirstFlags(for: state.readableFlagsData)
                notifyListeners = self.stateManager.updateStateWithoutNotifying(.ready)
            }
            if isSuperseded {
                let result: Result<Void, FlagsError> = self.experimentationOptOutMode == .disabled || isServingRequestedContext
                    ? .success(()) : .failure(.invalidResponse)
                DispatchQueue.global(qos: .utility).async {
                    complete(result, notifyListeners: nil, completion: takeCompletion())
                }
                return
            }
            guard let notifyListeners else {
                requestFlagAssignments(takeCompletion: takeCompletion)
                return
            }
            cancelTimeout()
            // No telemetry records configuration loads, so a console debug message is the only signal of a reuse.
            DD.logger.debug(Self.refetchAfterReuseMessage)
            Self.publishFirstFlags(publish)
            // The cache can be ready on the caller's stack. Keep completions off it, consistent with fetch completions.
            DispatchQueue.global(qos: .utility).async {
                complete(.success(()), notifyListeners: notifyListeners, completion: operationCompletion)
            }
        }
    }

    func reset() {
        let flagsDataStore = featureScope.flagsDataStore
        let clientName = clientName
        var callbacks: [PendingCacheReadCallback] = []
        var notifyListeners: (() -> Void)?

        _repositoryState.mutate { state in
            state.flagsData = nil
            state.cachedFlagsData = nil
            state.flagsDataVersion += 1
            state.contextUpdateID += 1
            state.latestRequestedContext = nil
            state.requestedOptOut = nil
            state.hasInvalidContext = false
            state.assignmentSubjectIsolationRequired = false
            state.hasExpiredFlags = false
            state.expiredContext = nil
            state.unservedExpiredContext = nil
            state.cancelExpirationCheck?()
            state.cancelExpirationCheck = nil
            state.expirationCheckDeadline = nil
            state.hasStaleFlags = false
            state.reachedStaleDeadline = nil
            cancelStaleCheck(in: &state)
            callbacks = state.finishWaitingForInitialFlagsData()
            notifyListeners = stateManager.updateStateWithoutNotifying(.notReady)
            // Order removal with reset so newer successes enqueue their writes after it.
            cachePersistenceQueue.async {
                flagsDataStore.removeFlagsData(forClientNamed: clientName)
            }
        }
        let pendingCompletions = callbacks.map { $0.prepare() }
        // Drain outside the lock: queued writes read the repository state.
        cachePersistenceQueue.sync {}
        Self.executePendingDiskReadCallbacks(pendingCompletions)
        notifyListeners?()
    }

    func flush() {
        cachePersistenceQueue.sync {}
    }
}
