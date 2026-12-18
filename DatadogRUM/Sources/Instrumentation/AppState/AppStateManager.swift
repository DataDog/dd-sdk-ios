/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal protocol AppStateManaging {
    /// Updates the app state based on the given application state.
    func updateAppState(state: AppState)
    /// Returns the previous app state via `completion` callback.
    func previousAppStateInfo(completion: @escaping (AppStateInfo?) -> Void)
    /// Builds the current app state.
    func currentAppStateInfo(completion: @escaping (AppStateInfo) -> Void)
}

/// Manages the app state changes observed during application lifecycle events such as application start, resume and termination.
internal final class AppStateManager: AppStateManaging {
    internal static let defaultQueue = DispatchQueue(
        label: "com.datadoghq.app-state-manager",
        qos: .utility
    )

    private let featureScope: FeatureScope
    private let initialStateGroup = DispatchGroup()
    private let initialStateQueue: DispatchQueue

    /// The last app state observed during application lifecycle events.
    @ReadWriteLock
    private var lastAppState: AppState?

    /// The last tracking consent saved in the app state.
    @ReadWriteLock
    private var lastTrackingConsent: TrackingConsent?

    /// The app state information of the last application run.
    @ReadWriteLock
    private var previousAppStateInfo: AppStateInfo?

    /// The app state information of this application run, as last written to the data store.
    @ReadWriteLock
    private var currentAppState: AppStateInfo?

    /// The process identifier of the app whose state is being monitored.
    let processId: UUID

    /// Returns true, if the app is running in a synthetic environment.
    let syntheticsEnvironment: Bool

    init(
        featureScope: FeatureScope,
        processId: UUID,
        syntheticsEnvironment: Bool,
        queue: DispatchQueue = AppStateManager.defaultQueue
    ) {
        self.featureScope = featureScope
        self.processId = processId
        self.syntheticsEnvironment = syntheticsEnvironment
        self.initialStateQueue = queue

        start()
    }

    private func start() {
        initialStateGroup.enter()
        self.readAppState { [weak self] in
            self?.previousAppStateInfo = $0
            // Updates wait for the current app state, so they apply to it.
            self?.storeCurrentAppState {
                self?.initialStateGroup.leave()
            }
        }
    }

    /// Updates the app state based on the given application state.
    ///
    /// For watchdog termination, we are interested in
    /// 1. whether the application was terminated using conventions methods or not.
    /// 2. whether the application was in the foreground or background when it was terminated.
    ///
    /// - Parameter state: The application state.
    #if !os(macOS)
    func updateAppState(state: AppState) {
        // this method can be called multiple times for the same state,
        // so we need to make sure we don't update the state multiple times
        guard state != lastAppState else {
            return
        }
        switch state {
        case .active:
            updateAppState { stateInfo in
                stateInfo?.isActive = true
            }
        case .inactive:
            // The app is still in the foreground, e.g. while it launches or under a system overlay.
            break
        case .background:
            updateAppState { stateInfo in
                stateInfo?.isActive = false
            }
        case .terminated:
            updateAppState { stateInfo in
                stateInfo?.wasTerminated = true
            }
        }
        lastAppState = state
    }
    #else
    func updateAppState(state: AppState) {
        // this method can be called multiple times for the same state,
        // so we need to make sure we don't update the state multiple times
        guard state != lastAppState else {
            return
        }
        switch state {
        case .active:
            updateAppState { stateInfo in
                stateInfo?.isActive = true
            }
        case .inactive, .lockScreen, .sleeping, .hidden:
            // Note: It's debatable if .lockScreen and .sleeping should be here.
            // The app may be in the foreground when the user comes back and logs
            // in.
            updateAppState { stateInfo in
                stateInfo?.isActive = false
            }
        case .terminating:
            updateAppState { stateInfo in
                stateInfo?.wasTerminated = true
            }
        }
        lastAppState = state
    }
    #endif

    /// Saves the given tracking consent in the app state, so the Watchdog Termination reported on next launch
    /// follows the consent the app had when it was terminated.
    ///
    /// - Parameter trackingConsent: The current tracking consent.
    func updateTrackingConsent(_ trackingConsent: TrackingConsent) {
        var didChange = false
        _lastTrackingConsent.mutate { lastTrackingConsent in
            didChange = lastTrackingConsent != trackingConsent
            lastTrackingConsent = trackingConsent
        }
        guard didChange else {
            return
        }
        updateAppState { stateInfo in
            stateInfo?.trackingConsent = trackingConsent
        }
    }

    /// Updates the app state in the data store with the given block.
    ///
    /// The update applies to the app state kept in memory, so concurrent updates of different fields
    /// do not overwrite each other, and the data store receives the writes in the same order.
    ///
    /// - Parameter block: The block to update the app state.
    private func updateAppState(block: @escaping (inout AppStateInfo?) -> Void) {
        onInitialStateLoaded { [weak self] in
            guard let self = self else {
                return
            }
            self._currentAppState.mutate { appState in
                guard appState != nil else {
                    return
                }
                block(&appState)
                DD.logger.debug("Updating app state in data store")
                self.featureScope.rumDataStore.setValue(appState, forKey: .appStateKey)
            }
        }
    }

    /// Returns the previous app state via `completion` block.
    /// - Parameter completion: The completion block called with the previous app state.
    func previousAppStateInfo(completion: @escaping (AppStateInfo?) -> Void) {
        onInitialStateLoaded { [weak self] in
            completion(self?.previousAppStateInfo)
        }
    }

    /// Builds the current app state asynchronously.
    /// - Parameter completion: The completion block called with the app state.
    func currentAppStateInfo(completion: @escaping (AppStateInfo) -> Void) {
        featureScope.context { context in
            let state: AppStateInfo = .init(
                appVersion: context.version,
                osVersion: context.os.version,
                systemBootTime: context.device.systemBootTime,
                appLaunchTime: context.launchInfo.processLaunchDate.timeIntervalSince1970,
                isDebugging: context.device.isDebugging,
                wasTerminated: false,
                isActive: true,
                vendorId: context.device.vendorId,
                processId: self.processId,
                trackingConsent: context.trackingConsent,
                syntheticsEnvironment: self.syntheticsEnvironment
            )
            completion(state)
        }
    }

    /// Builds the current app state and stores it in the data store.
    /// - Parameter completion: The completion block called once the app state is stored.
    func storeCurrentAppState(completion: @escaping () -> Void = {}) {
        currentAppStateInfo { [self] appState in
            _currentAppState.mutate { currentAppState in
                currentAppState = appState
                featureScope.rumDataStore.setValue(appState, forKey: .appStateKey)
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

// MARK: - Testing funcs

extension AppStateManager {
    /// Deletes the app state from the data store.
    /// Used for testing only.
    func deleteAppState() {
        DD.logger.debug("Deleting app state from data store")
        _currentAppState.mutate { currentAppState in
            currentAppState = nil
            featureScope.rumDataStore.removeValue(forKey: .appStateKey)
        }
    }
}
