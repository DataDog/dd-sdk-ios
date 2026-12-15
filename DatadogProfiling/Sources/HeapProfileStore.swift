/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
@preconcurrency import DatadogInternal

#if !os(watchOS) && !os(macOS)

/// Preserves one complete heap capture independently of uploaded profile batches.
internal final class HeapProfileStore: FeatureMessageReceiver, @unchecked Sendable {
    enum Constants {
        static let key = "heap-profile-checkpoint"
        static let maxAge: TimeInterval = 18 * 60 * 60
        static let maxSize = 10 * 1_024 * 1_024
    }

    private struct Checkpoint: Codable {
        let processLaunchTime: TimeInterval
        let capturedAt: Date
        let start: Date
        let end: Date
        let attachment: PprofAttachment
        let applicationID: String
        let sessionID: String
        let viewID: String?
        let viewName: String?
        let tags: String
    }

    private let featureScope: FeatureScope
    private let writer: ProfileWriter
    private let queue: DispatchQueue
    private let persistenceQueue: DispatchQueue
    private let dateProvider: DateProvider
    private let isEnabled: Bool
    private var currentContext: DatadogContext?
    private var didCheckPrevious = false
    private var didRevokeConsent = false
    @ReadWriteLock
    private var isSaving = false

    init(
        featureScope: FeatureScope,
        writer: ProfileWriter,
        isEnabled: Bool,
        queue: DispatchQueue = .init(label: "com.datadoghq.heap-profile-store", qos: .utility),
        persistenceQueue: DispatchQueue = .init(label: "com.datadoghq.heap-profile-persistence", qos: .utility),
        dateProvider: DateProvider = SystemDateProvider()
    ) {
        self.featureScope = featureScope
        self.writer = writer
        self.isEnabled = isEnabled
        self.queue = queue
        self.persistenceQueue = persistenceQueue
        self.dateProvider = dateProvider
        if !isEnabled {
            featureScope.dataStore.removeValue(forKey: Constants.key)
        }
    }

    func receive(message: FeatureMessage, from core: DatadogCoreProtocol) -> Bool {
        guard isEnabled, case .context(let context) = message else {
            return false
        }
        queue.async { [weak self] in
            self?.update(context: context)
        }
        return false
    }

    /// Checkpoints an already-encoded, sampled-in capture without another native harvest.
    func save(_ snapshot: ProfileSnapshot, context: DatadogContext) {
        guard isEnabled, context.trackingConsent == .granted,
              context.additionalContext(ofType: WatchdogTerminationContext.self) != nil,
              let rum = snapshot.rumContext,
              snapshot.attachment.filename == ProfileAttachments.Constants.heapPprofFilename,
              snapshot.attachment.data.count <= Constants.maxSize,
              !snapshot.attachment.data.isEmpty else {
            return
        }
        // A stalled disk must not accumulate encoded heaps or work on profiler queues.
        var shouldSave = false
        _isSaving.mutate { isSaving in
            if !isSaving {
                isSaving = true
                shouldSave = true
            }
        }
        guard shouldSave else {
            return
        }
        queue.async { [weak self] in
            guard let self else {
                return
            }
            guard currentContext?.trackingConsent != .notGranted else {
                isSaving = false
                return
            }
            // Request any previous-run read before enqueueing this process's replacement.
            if currentContext == nil {
                update(context: context)
            }
            let checkpoint = Checkpoint(
                processLaunchTime: context.launchInfo.processLaunchDate.timeIntervalSince1970,
                capturedAt: dateProvider.now,
                start: snapshot.start,
                end: snapshot.end,
                attachment: snapshot.attachment,
                applicationID: rum.applicationID,
                sessionID: rum.sessionID,
                viewID: rum.viewID,
                viewName: rum.viewName,
                tags: writer.tags(for: .trigger, in: context)
            )
            do {
                // Binary plists store Data directly, avoiding base64 expansion of the pprof.
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                let data = try encoder.encode(checkpoint)
                guard data.count <= Constants.maxSize else {
                    isSaving = false
                    return
                }
                featureScope.dataStoreContext { current, store in
                    guard current.trackingConsent == .granted else {
                        self.isSaving = false
                        return
                    }
                    // FeatureDataStore replaces values atomically, retaining the old file
                    // if replacement fails or the process dies before the rename.
                    store.setValue(data, forKey: Constants.key)
                    self.persistenceQueue.async {
                        // Keep consent processing responsive while waiting for disk I/O.
                        store.flush()
                        self.isSaving = false
                    }
                }
            } catch {
                isSaving = false
                DD.logger.error("Failed to encode heap profile checkpoint", error: error)
            }
        }
    }

    private func update(context: DatadogContext) {
        currentContext = context
        if context.trackingConsent == .notGranted {
            didRevokeConsent = true
            featureScope.dataStore.removeValue(forKey: Constants.key)
            return
        }
        guard isEnabled, !didCheckPrevious, context.trackingConsent == .granted,
              let termination = context.additionalContext(ofType: WatchdogTerminationContext.self) else {
            return
        }
        didCheckPrevious = true
        switch termination {
        case .notDetected:
            // No reason to read or retain a previous heap in memory on an ordinary launch.
            featureScope.dataStore.removeValue(forKey: Constants.key)
        case .detected:
            guard !didRevokeConsent else {
                return
            }
            featureScope.dataStore.value(forKey: Constants.key) { [weak self] result in
                self?.queue.async { [weak self] in
                    self?.recover(result, termination: termination)
                }
            }
        }
    }

    private func recover(_ result: DataStoreValueResult, termination: WatchdogTerminationContext) {
        guard !didRevokeConsent, let context = currentContext, context.trackingConsent == .granted,
              case let .detected(error, applicationID, sessionID, processLaunchDate) = termination,
              let data = result.data(), data.count <= Constants.maxSize,
              let checkpoint = try? PropertyListDecoder().decode(Checkpoint.self, from: data) else {
            return
        }
        let age = dateProvider.now.timeIntervalSince(checkpoint.capturedAt)
        guard age >= 0, age <= Constants.maxAge, checkpoint.start <= checkpoint.end,
              checkpoint.attachment.filename == ProfileAttachments.Constants.heapPprofFilename,
              !checkpoint.attachment.data.isEmpty,
              checkpoint.processLaunchTime == processLaunchDate.timeIntervalSince1970,
              checkpoint.processLaunchTime < context.launchInfo.processLaunchDate.timeIntervalSince1970,
              checkpoint.applicationID == applicationID,
              checkpoint.sessionID == sessionID else {
            return
        }
        var attributes: [AttributeKey: AttributeValue] = [
            RUMCoreContext.IDs.applicationID: checkpoint.applicationID,
            RUMCoreContext.IDs.sessionID: checkpoint.sessionID
        ]
        if let viewID = checkpoint.viewID {
            attributes[RUMCoreContext.IDs.viewID] = [viewID]
        }
        if let viewName = checkpoint.viewName {
            attributes[RUMCoreContext.IDs.viewName] = [viewName]
        }
        let snapshot = ProfileSnapshot(
            start: checkpoint.start,
            end: checkpoint.end,
            attachment: checkpoint.attachment,
            rumEvents: [.error(error)],
            attributes: attributes,
            tags: checkpoint.tags
        )
        // Once enqueued, normal feature storage owns upload retries and retention.
        writer.write([snapshot], operation: .trigger)
    }
}

#endif
