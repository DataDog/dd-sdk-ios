/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal protocol AppStateManaging {
    /// Returns the previous app state via `completion` callback.
    func previousAppStateInfo(completion: @escaping (AppStateInfo?) -> Void)
    /// Returns the app state of this application run via `completion` callback.
    func currentAppStateInfo(completion: @escaping (AppStateInfo) -> Void)
}

/// Manages the app state changes observed during application lifecycle events such as application start, resume and termination.
internal final class AppStateManager: AppStateManaging {
    internal static let defaultQueue = DispatchQueue(
        label: "com.datadoghq.app-state-manager",
        qos: .utility
    )

    /// The fields of the app state that can change during the application run. `nil` means that the field doesn't change.
    private struct Changes {
        var isActive: Bool?
        var wasTerminated: Bool?
        var trackingConsent: TrackingConsent?

        /// Applies the changes to the given app state.
        /// - Returns: `true` if the app state changed.
        func apply(to appState: inout AppStateInfo) -> Bool {
            let isActive = self.isActive ?? appState.isActive
            let wasTerminated = self.wasTerminated ?? appState.wasTerminated
            let trackingConsent = self.trackingConsent ?? appState.trackingConsent
            guard isActive != appState.isActive
                || wasTerminated != appState.wasTerminated
                || trackingConsent != appState.trackingConsent else {
                return false
            }
            appState.isActive = isActive
            appState.wasTerminated = wasTerminated
            appState.trackingConsent = trackingConsent
            return true
        }

        /// Replaces the fields that the given changes set.
        mutating func merge(_ changes: Changes) {
            isActive = changes.isActive ?? isActive
            wasTerminated = changes.wasTerminated ?? wasTerminated
            trackingConsent = changes.trackingConsent ?? trackingConsent
        }
    }

    /// The app state of this application run, and the changes received before it is built.
    private struct CurrentAppState {
        /// The app state of this application run. It is `nil` until it is built at start.
        var info: AppStateInfo?
        /// The changes received before the app state is built, applied once it is. Only the latest change of each field is kept.
        var pendingChanges = Changes()
    }

    private let featureScope: FeatureScope
    private let initialStateGroup = DispatchGroup()
    private let initialStateQueue: DispatchQueue

    /// The app state information of the last application run.
    @ReadWriteLock
    private var previousAppStateInfo: AppStateInfo?

    /// The app state of this application run. Changes apply to it right away, so they are compared
    /// against it, and the data store receives the writes in the same order.
    @ReadWriteLock
    private var currentAppState = CurrentAppState()

    init(
        featureScope: FeatureScope,
        processId: UUID,
        syntheticsEnvironment: Bool,
        queue: DispatchQueue = AppStateManager.defaultQueue
    ) {
        self.featureScope = featureScope
        self.initialStateQueue = queue

        start(processId: processId, syntheticsEnvironment: syntheticsEnvironment)
    }

    private func start(processId: UUID, syntheticsEnvironment: Bool) {
        initialStateGroup.enter()
        self.readAppState { [weak self] in
            self?.previousAppStateInfo = $0
            self?.storeCurrentAppState(processId: processId, syntheticsEnvironment: syntheticsEnvironment) {
                self?.initialStateGroup.leave()
            }
        }
    }

    /// Updates the app state of this application run from the given context, and writes it to the data store if it changed.
    ///
    /// For watchdog termination, we are interested in
    /// 1. whether the application was terminated using conventions methods or not.
    /// 2. whether the application was in the foreground or background when it was terminated.
    /// 3. the tracking consent the application had when it was terminated.
    ///
    /// - Parameter context: The current context.
    private func update(with context: DatadogContext) {
        var changes = lifecycleChanges(for: context.applicationStateHistory.currentState)
        changes.trackingConsent = context.trackingConsent

        _currentAppState.mutate { currentAppState in
            guard var appState = currentAppState.info else {
                currentAppState.pendingChanges.merge(changes)
                return
            }
            // A context message is sent after every RUM command, so most of them don't change the app state.
            guard changes.apply(to: &appState) else {
                return
            }
            currentAppState.info = appState
            DD.logger.debug("Updating app state in data store")
            featureScope.rumDataStore.setValue(appState, forKey: .appStateKey)
        }
    }

    #if !os(macOS)
    private func lifecycleChanges(for state: AppState) -> Changes {
        switch state {
        case .active:
            return Changes(isActive: true)
        case .inactive:
            // The app is still in the foreground, e.g. while it launches or under a system overlay.
            return Changes()
        case .background:
            return Changes(isActive: false)
        case .terminated:
            return Changes(wasTerminated: true)
        }
    }
    #else
    private func lifecycleChanges(for state: AppState) -> Changes {
        switch state {
        case .active:
            return Changes(isActive: true)
        case .inactive, .lockScreen, .sleeping, .hidden:
            // Note: It's debatable if .lockScreen and .sleeping should be here.
            // The app may be in the foreground when the user comes back and logs
            // in.
            return Changes(isActive: false)
        case .terminating:
            return Changes(wasTerminated: true)
        }
    }
    #endif

    /// Returns the previous app state via `completion` block.
    /// - Parameter completion: The completion block called with the previous app state.
    func previousAppStateInfo(completion: @escaping (AppStateInfo?) -> Void) {
        onInitialStateLoaded { [weak self] in
            completion(self?.previousAppStateInfo)
        }
    }

    /// Returns the app state of this application run via `completion` block, once it is built.
    /// - Parameter completion: The completion block called with the app state, on the context queue.
    func currentAppStateInfo(completion: @escaping (AppStateInfo) -> Void) {
        featureScope.context { [weak self] _ in
            guard let self else {
                return
            }
            guard let appState = self.currentAppState.info else {
                self.onInitialStateLoaded { self.currentAppStateInfo(completion: completion) }
                return
            }
            completion(appState)
        }
    }

    /// Builds the app state of this application run, applies the changes received so far and stores it in the data store.
    /// - Parameters:
    ///   - processId: The process identifier of the app whose state is being monitored.
    ///   - syntheticsEnvironment: Whether the app is running in a synthetic environment.
    ///   - completion: The completion block called once the app state is stored.
    private func storeCurrentAppState(processId: UUID, syntheticsEnvironment: Bool, completion: @escaping () -> Void) {
        featureScope.context { [weak self] context in
            var appState: AppStateInfo = .init(
                appVersion: context.version,
                osVersion: context.os.version,
                systemBootTime: context.device.systemBootTime,
                appLaunchTime: context.launchInfo.processLaunchDate.timeIntervalSince1970,
                isDebugging: context.device.isDebugging,
                wasTerminated: false,
                isActive: true,
                vendorId: context.device.vendorId,
                processId: processId,
                trackingConsent: context.trackingConsent,
                syntheticsEnvironment: syntheticsEnvironment
            )
            guard let self else {
                completion()
                return
            }
            self._currentAppState.mutate { currentAppState in
                _ = currentAppState.pendingChanges.apply(to: &appState)
                currentAppState = CurrentAppState(info: appState)
                self.featureScope.rumDataStore.setValue(appState, forKey: .appStateKey)
            }
            completion()
        }
    }

    /// Reads the app state from the data store asynchronously.
    /// - Parameter completion: The completion block called with the app state.
    func readAppState(completion: @escaping (AppStateInfo?) -> Void) {
        featureScope.rumDataStore.value(forKey: .appStateKey) { (state: AppStateInfo?) in
            DD.logger.debug("Reading app state from data store.")
            completion(state)
        }
    }

    /// Runs `completion` once initial state completes.
    private func onInitialStateLoaded(_ completion: @escaping () -> Void) {
        initialStateGroup.notify(queue: initialStateQueue, execute: completion)
    }
}

extension AppStateManager: FeatureMessageReceiver {
    /// Updates the app state of this application run from the context message. Other messages are ignored.
    /// - Parameters:
    ///   - message: The feature message.
    ///   - core: The core instance.
    /// - Returns: Always `false`, because it doesn't block the message propagation.
    func receive(message: FeatureMessage, from core: DatadogCoreProtocol) -> Bool {
        guard case .context(let context) = message else {
            return false
        }

        update(with: context)
        return false
    }
}

// MARK: - Testing funcs

extension AppStateManager {
    /// Deletes the app state from the data store.
    /// Used for testing only.
    func deleteAppState() {
        DD.logger.debug("Deleting app state from data store")
        featureScope.rumDataStore.removeValue(forKey: .appStateKey)
    }
}
