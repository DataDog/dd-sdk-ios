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

    private let featureScope: FeatureScope
    private let initialStateGroup = DispatchGroup()
    private let initialStateQueue: DispatchQueue

    /// The app state information of the last application run.
    @ReadWriteLock
    private var previousAppStateInfo: AppStateInfo?

    /// The app state information of this application run. It is `nil` until it is built at start.
    @ReadWriteLock
    private var currentAppState: AppStateInfo?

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
            self?.storeCurrentAppState(processId: processId, syntheticsEnvironment: syntheticsEnvironment)
            self?.initialStateGroup.leave()
        }
    }

    /// Updates the app state from the given context, and writes it to the data store if it changed.
    /// - Parameter context: The current context.
    private func updateAppState(with context: DatadogContext) {
        _currentAppState.mutate { currentAppState in
            // If the app state is not built yet, it will be built from the latest context.
            guard var appState = currentAppState else {
                return
            }
            update(&appState, with: context)
            // A context message is sent after every RUM command, so most of them don't change the app state.
            guard appState != currentAppState else {
                return
            }
            currentAppState = appState
            DD.logger.debug("Updating app state in data store")
            featureScope.rumDataStore.setValue(appState, forKey: .appStateKey)
        }
    }

    /// Updates the given app state from the context.
    ///
    /// For watchdog termination, we are interested in
    /// 1. whether the application was terminated using conventions methods or not.
    /// 2. whether the application was in the foreground or background when it was terminated.
    /// 3. the tracking consent the application had when it was terminated.
    private func update(_ appState: inout AppStateInfo, with context: DatadogContext) {
        appState.trackingConsent = context.trackingConsent

        switch context.applicationStateHistory.currentState {
        case .active:
            appState.isActive = true
        #if !os(macOS)
        case .inactive:
            // The app is still in the foreground, e.g. while it launches or under a system overlay.
            break
        case .background:
            appState.isActive = false
        case .terminated:
            appState.wasTerminated = true
        #else
        case .inactive, .lockScreen, .sleeping, .hidden:
            // Note: It's debatable if .lockScreen and .sleeping should be here.
            // The app may be in the foreground when the user comes back and logs
            // in.
            appState.isActive = false
        case .terminating:
            appState.wasTerminated = true
        #endif
        }
    }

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
            guard let appState = self.currentAppState else {
                self.onInitialStateLoaded { self.currentAppStateInfo(completion: completion) }
                return
            }
            completion(appState)
        }
    }

    /// Builds the app state of this application run and stores it in the data store.
    /// - Parameters:
    ///   - processId: The process identifier of the app whose state is being monitored.
    ///   - syntheticsEnvironment: Whether the app is running in a synthetic environment.
    private func storeCurrentAppState(processId: UUID, syntheticsEnvironment: Bool) {
        featureScope.context { [self] context in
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
            update(&appState, with: context)
            _currentAppState.mutate { currentAppState in
                currentAppState = appState
                featureScope.rumDataStore.setValue(appState, forKey: .appStateKey)
            }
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

        updateAppState(with: context)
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
