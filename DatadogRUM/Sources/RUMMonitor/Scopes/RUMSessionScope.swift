/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal class RUMSessionScope: RUMScope, RUMContextProvider {
    struct Constants {
        /// If no interaction is registered within this period, a new session is started.
        static let sessionTimeoutDuration: TimeInterval = 15 * 60 // 15 minutes
        /// Maximum duration of a session. If it gets exceeded, a new session is started.
        static let sessionMaxDuration: TimeInterval = 4 * 60 * 60 // 4 hours
    }

    /// Whether a session is timed out due to inactivity, given the clock reading of its last interaction.
    /// Both readings come from `MonotonicClock`, never from `RUMCommand.time`.
    static func hasTimedOut(lastInteraction: TimeInterval, now: TimeInterval) -> Bool {
        now - lastInteraction >= Constants.sessionTimeoutDuration
    }

    /// Whether a session has exceeded its maximum duration, given the clock reading of its start.
    /// Both readings come from `MonotonicClock`, never from `RUMCommand.time`.
    static func hasExpired(sessionStart: TimeInterval, now: TimeInterval) -> Bool {
        now - sessionStart >= Constants.sessionMaxDuration
    }

    /// The reason of ending a session.
    enum EndReason: String {
        /// The session timed out because it received no interaction for x minutes.
        /// See: ``Constants.sessionTimeoutDuration``.
        case timeOut
        /// The session expired because it exceeded max duration.
        /// See: ``Constants.sessionMaxDuration``.
        case maxDuration
        /// The session was ended manually with ``RUMMonitorProtocol.stopSession()`` API.
        case stopAPI
    }

    /// Snapshot of a manually-tracked view's identity, taken when it gets auto-stopped on `.didEnterBackground`,
    /// so it can be restarted with the same identity/name/path/attributes on `.willEnterForeground`.
    private struct SuspendedManualView {
        let identity: ViewIdentifier
        let name: String
        let path: String
        let attributes: [AttributeKey: AttributeValue]
    }

    // MARK: - Child Scopes

    /// Active View scopes. Scopes are added / removed when the View starts / stops displaying.
    private(set) var viewScopes: [RUMViewScope] = [] {
        didSet {
            let previousActiveViewUUID = activeView?.viewUUID
            let nextActiveView = viewScopes.last(where: { $0.isActiveView })
            if previousActiveViewUUID != nextActiveView?.viewUUID, let previousActiveViewUUID {
                dependencies.viewCache.markInactive(id: previousActiveViewUUID.toRUMDataFormat)
            }
            activeView = nextActiveView
            if !state.hasTrackedAnyView && !viewScopes.isEmpty {
                state = RUMSessionState(
                    sessionUUID: state.sessionUUID,
                    isSampled: state.isSampled,
                    isInitialSession: state.isInitialSession,
                    hasTrackedAnyView: true,
                    didStartWithReplay: state.didStartWithReplay,
                    hasTimeseries: state.hasTimeseries
                )
            }
        }
    }

    /// Current active view.
    private var activeView: RUMViewScope?

    /// If there is an active view.
    private var hasActiveView: Bool { activeView != nil }

    /// Information about the application state since `RUM.enable()` was called.
    private let applicationState: RUMApplicationState
    /// Feature Operation manager for processing Feature Operation commands.
    private lazy var featureOperationManager: RUMFeatureOperationManager = {
        RUMFeatureOperationManager(parent: self, dependencies: dependencies, sessionSampler: sampler)
    }()

    #if !os(watchOS)
    /// App launch manager to process TTID and TTFD commands.
    private lazy var appLaunchManager: RUMAppLaunchManager = {
        RUMAppLaunchManager(
            parent: self,
            dependencies: dependencies,
            telemetryController: AppLaunchMetricController(telemetry: dependencies.telemetry)
        )
    }()
    #endif

    /// Information about this session state, shared with `CrashContext`.
    private var state: RUMSessionState {
        didSet {
            dependencies.fatalErrorContext.sessionState = state
        }
    }

    // MARK: - Initialization

    unowned let parent: RUMContextProvider

    /// Container bundling dependencies for this scope.
    let dependencies: RUMScopeDependencies

    /// Automatically detect background events by creating "Background" view if no other view is active
    let trackBackgroundEvents: Bool

    /// This Session UUID.
    let sessionUUID: RUMUUID
    /// The precondition that led to the creation of this session.
    /// TODO: RUM-1650 This should become non-optional after all preconditions are implemented.
    let startPrecondition: RUMSessionPrecondition?
    /// The deterministic sampler for this session, seeded from the session UUID.
    let sampler: DeterministicSampler
    /// If the session is currently active. Set to `false` upon reaching the `EndReason`.
    var isActive: Bool { endReason == nil }
    /// If this is the very first session created in the current app process (`false` for session created upon expiration of a previous one).
    let isInitialSession: Bool
    /// The start time of this Session, measured in device date. In initial session this is the time of SDK init.
    /// Reported in events; `sessionStart` is what bounds the session's lifetime.
    let sessionStartTime: Date
    /// Captured monotonic time of the command starting this session, used to measure its maximum duration.
    let sessionStart: TimeInterval
    /// Captured monotonic time of the last RUM interaction, used to measure inactivity.
    private(set) var lastInteraction: TimeInterval
    /// Indicates whether the "ApplicationLaunch" view was active when the app entered the background.
    private var hadApplicationLaunchViewWhenEnteringBackground: Bool? = nil
    /// Identity of a manually-tracked view that this scope auto-stopped on `.didEnterBackground` and that should be
    /// restarted (with the same identity/name/path/attributes) on `.willEnterForeground`. `nil` if there is no such view.
    private var suspendedManualView: SuspendedManualView? = nil
    /// The reason why this session has ended or `nil` if it is still active.
    private(set) var endReason: EndReason? {
        didSet {
            if oldValue == nil, endReason != nil {
                deactivateActiveView()
            }
            if endReason != nil {
                dependencies.timeseriesCollector?.stop(sessionID: sessionUUID.toRUMDataFormat)
            }
        }
    }

    /// Counter to track the index of views in this session. Starts at 0 for the first view.
    private var nextViewIndex: Int = 0

    private let interactionToNextViewMetric: INVMetricTracking?

    init(
        isInitialSession: Bool,
        parent: RUMContextProvider,
        startTime: Date,
        monotonicStartTime: TimeInterval,
        startPrecondition: RUMSessionPrecondition?,
        context: DatadogContext,
        dependencies: RUMScopeDependencies,
        applicationState: RUMApplicationState,
        resumingViewScope: RUMViewScope? = nil,
        presetSessionUUID: RUMUUID? = nil
    ) {
        // `presetSessionUUID` is created synchronously in `RUM.enable()` for the initial session, so the
        // sampler derived from it is exposed through `SessionSampler` before `RUM.enable()` returns.
        // Every other session generates its ID here, as before.
        let sessionUUID = presetSessionUUID ?? dependencies.rumUUIDGenerator.generateUnique()

        self.parent = parent
        self.dependencies = dependencies
        self.applicationState = applicationState
        self.sampler = DeterministicSampler(
            uuid: sessionUUID.rawValue,
            samplingRate: dependencies.samplingRate
        )
        self.startPrecondition = startPrecondition
        self.sessionUUID = sessionUUID
        self.isInitialSession = isInitialSession
        self.sessionStartTime = startTime
        // Use the starting command's captured monotonic time, so queue latency does not shift the
        // session's lifetime. `startTime` remains the wall-clock date reported in events.
        self.sessionStart = monotonicStartTime
        self.lastInteraction = self.sessionStart
        self.trackBackgroundEvents = dependencies.trackBackgroundEvents
        self.endReason = nil
        self.state = RUMSessionState(
            sessionUUID: sessionUUID.rawValue,
            isSampled: sampler.isSampled,
            isInitialSession: isInitialSession,
            hasTrackedAnyView: false,
            didStartWithReplay: context.hasReplay
        )
        self.interactionToNextViewMetric = dependencies.interactionToNextViewMetricFactory()

        if sampler.isSampled {
            // Start tracking "RUM Session Ended" metric for this session
            dependencies.sessionEndedMetric.startMetric(
                sessionID: sessionUUID,
                precondition: startPrecondition,
                context: context
            )
        }

        if let viewScope = resumingViewScope {
            startView(
                isInitialView: false,
                dependencies: dependencies,
                identity: viewScope.identity,
                path: viewScope.viewPath,
                name: viewScope.viewName,
                customTimings: [:],
                startTime: startTime,
                serverTimeOffset: viewScope.serverTimeOffset,
                hasReplay: context.hasReplay,
                instrumentationType: viewScope.instrumentationType
            )
        }

        // Update fatal error context with recent RUM session state:
        dependencies.fatalErrorContext.sessionState = state

        if sampler.isSampled {
            dependencies.timeseriesCollector?.start(
                sessionID: sessionUUID.toRUMDataFormat,
                applicationID: dependencies.rumApplicationID,
                sessionType: dependencies.sessionType
            )
            if !context.applicationStateHistory.currentState.isRunningInForeground {
                dependencies.timeseriesCollector?.pause(sessionID: sessionUUID.toRUMDataFormat)
            }
        }
    }

    /// Creates a new Session upon expiration of the previous one.
    convenience init(
        from expiredSession: RUMSessionScope,
        startTime: Date,
        monotonicStartTime: TimeInterval,
        startPrecondition: RUMSessionPrecondition?,
        context: DatadogContext,
        transferActiveView: Bool,
        applicationState: RUMApplicationState
    ) {
        self.init(
            // If the expired session was marked as "initial" but didn’t track any views, mark this new session as the new "initial".
            isInitialSession: expiredSession.state.isInitialSession && !expiredSession.state.hasTrackedAnyView,
            parent: expiredSession.parent,
            startTime: startTime,
            monotonicStartTime: monotonicStartTime,
            startPrecondition: startPrecondition,
            context: context,
            dependencies: expiredSession.dependencies,
            applicationState: applicationState
        )

        // Transfer active View to new `RUMViewScope`:
        if transferActiveView {
            if let lastActiveView = expiredSession.viewScopes.last(where: { $0.isActiveView }) {
                let activeView = RUMViewScope(
                    isInitialView: false,
                    parent: self,
                    dependencies: dependencies,
                    identity: lastActiveView.identity,
                    path: lastActiveView.viewPath,
                    name: lastActiveView.viewName,
                    customTimings: lastActiveView.customTimings,
                    startTime: startTime,
                    serverTimeOffset: context.serverTimeOffset,
                    interactionToNextViewMetric: interactionToNextViewMetric,
                    viewIndexInSession: nextViewIndex,
                    instrumentationType: lastActiveView.instrumentationType
                )
                self.viewScopes = [activeView]
                self.activeView = activeView
                dependencies.viewCache.insert(
                    id: activeView.viewUUID.toRUMDataFormat,
                    timestamp: startTime.timeIntervalSince1970.dd.toInt64Milliseconds,
                    hasReplay: context.hasReplay,
                    isActive: true
                )
                nextViewIndex += 1
            } else {
                self.viewScopes = []
            }
        }
    }

    // MARK: - RUMContextProvider

    var context: RUMContext {
        var context = parent.context
        context.sessionID = sessionUUID
        context.activeViewID = activeView?.viewUUID
        context.activeViewName = activeView?.viewName
        context.isSessionActive = isActive
        context.sessionPrecondition = startPrecondition
        return context
    }

    var attributes: [AttributeKey: AttributeValue] { [:] }

    // MARK: - RUMScope

    func process(command: RUMCommand, context: DatadogContext, writer: Writer) -> Bool {
        process(command: command, monotonicTime: dependencies.monotonicClock.elapsedTime, context: context, writer: writer)
    }

    /// Processes a command using its captured monotonic time to evaluate session lifetime.
    /// - Parameter monotonicTime: The monotonic clock reading captured before queueing or buffering.
    func process(command: RUMCommand, monotonicTime: TimeInterval, context: DatadogContext, writer: Writer) -> Bool {
        let command = command.resolvingResourceOwners(in: viewScopes)
        // Use monotonic time captured before queueing, independently of processing delays and
        // `command.time`, which may hold a cross-platform SDK's timestamp.
        let now = monotonicTime

        // A stopped session kept for its pending Resources keeps `.stopAPI` when it times out or expires,
        // so the application scope drops it instead of refreshing it into a second active session.
        if hasTimedOut(now: now) {
            if isActive {
                endReason = .timeOut
            }
            return false // end this session (no longer keep the session scope)
        }
        if hasExpired(now: now) {
            if isActive {
                endReason = .maxDuration
            }
            return false // end this session (no longer keep the session scope)
        }

        if command.isUserInteraction {
            // Concurrent callers can enqueue commands in a different order from their receipt times.
            lastInteraction = max(lastInteraction, now)
        }

        if !sampler.isSampled {
            // Make sure sessions end even if they are not sampled
            if command is RUMStopSessionCommand {
                endReason = .stopAPI
                dependencies.fatalErrorContext.sessionDidStop()
                dependencies.watchdogTermination?.sessionDidStop(sessionID: sessionUUID.toRUMDataFormat)
                return false // end this session (no longer keep the session scope)
            }

            return true // keep this session until it gets ended by any `endReason`
        }

        // Persist that this session has timeseries data, so a crash reported in the next process can tell.
        // Only the active session publishes it: an ended session kept for pending resources must not replace
        // the state of the session that follows it.
        if isActive,
           !state.hasTimeseries,
           dependencies.timeseriesCollector?.hasCollectedData(sessionID: sessionUUID.toRUMDataFormat) == true {
            state = RUMSessionState(
                sessionUUID: state.sessionUUID,
                isSampled: state.isSampled,
                isInitialSession: state.isInitialSession,
                hasTrackedAnyView: state.hasTrackedAnyView,
                didStartWithReplay: state.didStartWithReplay,
                hasTimeseries: true
            )
        }

        var deactivating = false
        if isActive {
            invalidateSuspendedManualViewIfNeeded(on: command)

            switch command {
            case _ as RUMStopSessionCommand:
                dependencies.sessionEndedMetric.trackWasStopped(sessionID: self.context.sessionID)
                endReason = .stopAPI
                deactivating = true
                dependencies.fatalErrorContext.sessionDidStop()
                dependencies.watchdogTermination?.sessionDidStop(sessionID: sessionUUID.toRUMDataFormat)

            case let startApplicationCommand as RUMApplicationStartCommand:
                startApplicationLaunchView(on: startApplicationCommand, context: context, writer: writer)

            case let startViewCommand as RUMStartViewCommand:
                // Start view scope explicitly on receiving "start view" command
                startView(on: startViewCommand, context: context)
            case let stopActiveViewCommand as RUMStopActiveViewCommand:
                stopActiveView(on: stopActiveViewCommand, context: context, writer: writer)
            case let appLifecycleCommand as RUMHandleAppLifecycleEventCommand where appLifecycleCommand.event == .didEnterBackground:
                hadApplicationLaunchViewWhenEnteringBackground = activeView?.viewPath == RUMOffViewEventsHandlingRule.Constants.applicationLaunchViewURL
                if dependencies.trackViewsAutomaticStopOnBackground {
                    stopActiveManualViewIfNeeded(on: appLifecycleCommand, context: context, writer: writer)
                }
                dependencies.timeseriesCollector?.pause(sessionID: sessionUUID.toRUMDataFormat)
            case let appLifecycleCommand as RUMHandleAppLifecycleEventCommand where appLifecycleCommand.event == .willEnterForeground:
                if hadApplicationLaunchViewWhenEnteringBackground == true {
                    startApplicationLaunchView(on: appLifecycleCommand, context: context, writer: writer)
                }
                hadApplicationLaunchViewWhenEnteringBackground = nil
                dependencies.timeseriesCollector?.resume(sessionID: sessionUUID.toRUMDataFormat)
                restartSuspendedManualViewIfNeeded(on: appLifecycleCommand, context: context, writer: writer)

            case let operationStepVitalCommand as RUMOperationStepVitalCommand:
                // Forward command to the feature operation manager
                featureOperationManager.process(
                    operationStepVitalCommand,
                    context: context,
                    writer: writer,
                    activeView: activeView
                )
            case let command as RUMTimeToInitialDisplayCommand:
                #if !os(watchOS)
                appLaunchManager.process(command, context: context, writer: writer, activeView: activeView)
                #endif
                if let firstFrameReader = dependencies.firstFrameReader {
                    dependencies.renderLoopObserver?.unregister(firstFrameReader)
                }
                // command doesn't need to be propagated to other scopes
                return true
            case let command as RUMTimeToFullDisplayCommand:
                #if !os(watchOS)
                appLaunchManager.process(command, context: context, writer: writer, activeView: activeView)
                #endif
                // command doesn't need to be propagated to other scopes
                return true
            default:
                if !hasActiveView {
                    handleOffViewCommand(command: command, context: context, writer: writer)
                }
            }
        }

        // Propagate command
        viewScopes = viewScopes.scopes(byPropagating: command, context: context, writer: writer)

        if (isActive || deactivating) && !hasActiveView {
            // If this session is active and there is no active view, update fatal error context accordingly, so eventual
            // error won't be associated to an inactive view and instead we will consider starting background view to track it.
            // We also want to send this as a session is being stopped.
            // It means that with Background Events Tracking disabled, eventual off-view crashes will be dropped
            // similar to how we drop other events.
            dependencies.fatalErrorContext.view = nil
        }

        if let command = command as? RUMAddViewLoadingTime {
            if viewScopes.isEmpty {
                DD.logger.warn("No view found to add the loading time.")
                dependencies.telemetry.usage(event: .addViewLoadingTime(.init(noActiveView: false, noView: true, overwritten: command.overwrite)))
            } else if !hasActiveView {
                DD.logger.warn("No active view found to add the loading time.")
                dependencies.telemetry.usage(event: .addViewLoadingTime(.init(noActiveView: true, noView: false, overwritten: command.overwrite)))
            }
        }

        return isActive || !viewScopes.isEmpty
    }

    // MARK: - RUMCommands Processing

    private func startView(on command: RUMStartViewCommand, context: DatadogContext) {
        let isStartingInitialView = isInitialSession && !state.hasTrackedAnyView
        startView(
            isInitialView: isStartingInitialView,
            dependencies: dependencies,
            identity: command.identity,
            path: command.path,
            name: command.name,
            customTimings: [:],
            startTime: command.time,
            serverTimeOffset: context.serverTimeOffset,
            hasReplay: context.hasReplay,
            instrumentationType: command.instrumentationType
        )
    }

    private func startView(
        isInitialView: Bool,
        dependencies: RUMScopeDependencies,
        identity: ViewIdentifier,
        path: String,
        name: String,
        customTimings: [String: Int64],
        startTime: Date,
        serverTimeOffset: TimeInterval,
        hasReplay: Bool?,
        instrumentationType: InstrumentationType? = nil
    ) {
        let scope = RUMViewScope(
            isInitialView: isInitialView,
            parent: self,
            dependencies: dependencies,
            identity: identity,
            path: path,
            name: name,
            customTimings: customTimings,
            startTime: startTime,
            serverTimeOffset: serverTimeOffset,
            interactionToNextViewMetric: interactionToNextViewMetric,
            viewIndexInSession: nextViewIndex,
            instrumentationType: instrumentationType
        )
        nextViewIndex += 1

        if path != RUMOffViewEventsHandlingRule.Constants.applicationLaunchViewURL {
            applicationState.numberOfNonApplicationLaunchViewsCreated += 1
        }

        viewScopes.append(scope)

        let id = scope.viewUUID.toRUMDataFormat

        // Cache the view id at each view start
        dependencies.viewCache.insert(
            id: id,
            timestamp: startTime.timeIntervalSince1970.dd.toInt64Milliseconds,
            hasReplay: hasReplay,
            isActive: true
        )
    }

    deinit {
        dependencies.watchdogTermination?.sessionDidComplete(sessionID: sessionUUID.toRUMDataFormat)
        deactivateActiveView()
    }

    private func deactivateActiveView() {
        guard let activeView else {
            return
        }
        dependencies.viewCache.markInactive(id: activeView.viewUUID.toRUMDataFormat)
    }

    private func startApplicationLaunchView(on command: RUMCommand, context: DatadogContext, writer: Writer) {
        let isActivePrewarm = context.launchInfo.launchReason == .prewarming
        let startTime: Date

        if command is RUMApplicationStartCommand {
            if context.applicationStateHistory.initialState == .active {
                // The SDK was initialized after the app became active, not during
                // `application(_:didFinishLaunchingWithOptions:)`. This can happen
                // with lazy initialization from already presented view, or if the SDK
                // was stopped and later re-initialized during runtime.
                startTime = sessionStartTime
            } else {
                // For prewarmed apps, use session start time; otherwise, use launch time.
                //
                // RUM-8372: In practice, `isActivePrewarm == true` is never reached here because
                // prewarmed apps start in the BACKGROUND state, and the ApplicationLaunch view is never created in that case.
                startTime = isActivePrewarm ? sessionStartTime : context.launchInfo.processLaunchDate
            }
        } else {
            // Lazily starting the ApplicationLaunch view to capture events that would
            // otherwise be lost due to the absence of an active view.
            startTime = command.time
        }

        startView(
            isInitialView: true,
            dependencies: dependencies,
            identity: ViewIdentifier(RUMOffViewEventsHandlingRule.Constants.applicationLaunchViewURL),
            path: RUMOffViewEventsHandlingRule.Constants.applicationLaunchViewURL,
            name: RUMOffViewEventsHandlingRule.Constants.applicationLaunchViewName,
            customTimings: [:],
            startTime: startTime,
            serverTimeOffset: context.serverTimeOffset,
            hasReplay: context.hasReplay
        )
    }

    /// Stops the currently active view (if any), regardless of its identity. Backs the public no-argument `stopView()` API.
    ///
    /// This is a no-op if there is no active view.
    private func stopActiveView(on command: RUMStopActiveViewCommand, context: DatadogContext, writer: Writer) {
        guard let activeView = activeView else {
            return
        }

        let stopCommand = RUMStopViewCommand(
            time: command.time,
            globalAttributes: command.globalAttributes,
            attributes: command.attributes,
            identity: activeView.identity
        )
        viewScopes = viewScopes.scopes(byPropagating: stopCommand, context: context, writer: writer)
    }

    /// Stops the currently active manually-tracked view (if any) when the app enters background, mirroring the behavior
    /// already applied to automatically-tracked (UIKit/SwiftUI) views by `RUMViewsHandler`. The view's identity is
    /// remembered so it can be restarted on `.willEnterForeground` (see `restartSuspendedManualViewIfNeeded`).
    ///
    /// This is a no-op if there is no active view, or if the active view isn't manually-tracked.
    private func stopActiveManualViewIfNeeded(on command: RUMHandleAppLifecycleEventCommand, context: DatadogContext, writer: Writer) {
        guard let activeView = activeView, activeView.instrumentationType == .manual else {
            return
        }

        suspendedManualView = SuspendedManualView(
            identity: activeView.identity,
            name: activeView.viewName,
            path: activeView.viewPath,
            attributes: activeView.attributes
        )

        let stopCommand = RUMStopViewCommand(
            time: command.time,
            globalAttributes: command.globalAttributes,
            attributes: [:],
            identity: activeView.identity
        )
        viewScopes = viewScopes.scopes(byPropagating: stopCommand, context: context, writer: writer)
    }

    /// Restarts (with the same identity/name/path/attributes) a manually-tracked view that was previously auto-stopped
    /// by `stopActiveManualViewIfNeeded` when the app entered background. No-op if there is no such view.
    private func restartSuspendedManualViewIfNeeded(on command: RUMHandleAppLifecycleEventCommand, context: DatadogContext, writer: Writer) {
        guard let suspendedManualView = suspendedManualView else {
            return
        }

        self.suspendedManualView = nil

        let startCommand = RUMStartViewCommand(
            time: command.time,
            identity: suspendedManualView.identity,
            name: suspendedManualView.name,
            path: suspendedManualView.path,
            globalAttributes: command.globalAttributes,
            attributes: suspendedManualView.attributes,
            instrumentationType: .manual
        )
        startView(on: startCommand, context: context)
        // As for an explicit start, the new view applies its attributes and sends its first update, and any other
        // active view (e.g. one restarted by `RUMViewsHandler`) is deactivated.
        viewScopes = viewScopes.scopes(byPropagating: startCommand, context: context, writer: writer)
    }

    /// Drops the manually-tracked view suspended on `.didEnterBackground` if the app explicitly stops it, stops the
    /// active view, or starts another manual view before returning to foreground.
    ///
    /// Automatic starts (e.g. `RUMViewsHandler` restarting its view on `.willEnterForeground`) don't drop it.
    private func invalidateSuspendedManualViewIfNeeded(on command: RUMCommand) {
        guard let suspendedManualView = suspendedManualView else {
            return
        }

        switch command {
        case let command as RUMStopViewCommand where command.identity == suspendedManualView.identity:
            self.suspendedManualView = nil
        case is RUMStopActiveViewCommand:
            self.suspendedManualView = nil
        case let command as RUMStartViewCommand where command.instrumentationType == .manual:
            self.suspendedManualView = nil
        default:
            break
        }
    }

    private func handleOffViewCommand(command: RUMCommand, context: DatadogContext, writer: Writer) {
        let handlingRule = RUMOffViewEventsHandlingRule(
            applicationState: applicationState,
            sessionState: state,
            isAppInForeground: context.applicationStateHistory.currentState.isRunningInForeground,
            isBETEnabled: trackBackgroundEvents,
            command: command
        )

        switch handlingRule {
        case .handleInBackgroundView where command.canStartBackgroundView:
            startBackgroundView(on: command, context: context)
        case .handleInApplicationLaunchView where command.canStartApplicationLaunchView:
            startApplicationLaunchView(on: command, context: context, writer: writer)
        default:
            if let missedEventType = command.missedEventType {
                // In case there was an event missed due to no active view, track it in Session Ended metric
                dependencies.sessionEndedMetric.track(missedEventType: missedEventType, in: sessionUUID)
            }

            if !(isSilentOffViewCommand(command: command)) {
                // As no view scope will handle this command, warn the user on dropping it.
                DD.logger.warn(
                """
                \(String(describing: command)) was detected, but no view is active. To track views automatically, configure
                `RUM.Configuration.uiKitViewsPredicate` or use `.trackRUMView()` modifier in SwiftUI. You can also track views manually
                with `RUMMonitor.shared().startView()` and `RUMMonitor.shared().stopView()`.
                """
                )
            }
        }
    }

    private func isSilentOffViewCommand(command: RUMCommand) -> Bool {
        // It is expected to receive 'keep alive' while no active view (when tracking WebView events), and performance metric
        // updates are sent automatically by cross platform frameworks whether a view is active or not, resulting in log
        // spam.
        return command is RUMKeepSessionAliveCommand || command is RUMUpdatePerformanceMetric || command is RUMHandleAppLifecycleEventCommand
    }

    private func startBackgroundView(on command: RUMCommand, context: DatadogContext) {
        let isStartingInitialView = isInitialSession && !state.hasTrackedAnyView

        startView(
            isInitialView: isStartingInitialView,
            dependencies: dependencies,
            identity: ViewIdentifier(RUMOffViewEventsHandlingRule.Constants.backgroundViewURL),
            path: RUMOffViewEventsHandlingRule.Constants.backgroundViewURL,
            name: RUMOffViewEventsHandlingRule.Constants.backgroundViewName,
            customTimings: [:],
            startTime: command.time,
            serverTimeOffset: context.serverTimeOffset,
            hasReplay: context.hasReplay
        )
    }

    private func hasTimedOut(now: TimeInterval) -> Bool {
        Self.hasTimedOut(lastInteraction: lastInteraction, now: now)
    }

    private func hasExpired(now: TimeInterval) -> Bool {
        Self.hasExpired(sessionStart: sessionStart, now: now)
    }
}
