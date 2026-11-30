/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// The one exposure verdict of an evaluation, shared by the Datadog send and the customer hook.
internal struct ExposureDecision: Equatable {
    /// A successful evaluation of an allocation that logs exposures, repeats included.
    let isExposure: Bool
    /// For an exposure (`isExposure`), the exposure cache holds the same allocation, variant and serial ID for the subject and flag.
    let isCacheHit: Bool

    /// A new exposure. The Datadog write depends on exposure tracking and the tracking consent.
    var shouldSend: Bool { isExposure && !isCacheHit }

    static let notAnExposure = ExposureDecision(isExposure: false, isCacheHit: false)
}

internal protocol ExposureLogging {
    /// Records the exposure in the cache and returns the verdict. Call it for successful evaluations.
    /// - Parameter sendsToDatadog: `false` records in the cache and writes no event, whatever exposure tracking is set to.
    @discardableResult
    func logExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext,
        sendsToDatadog: Bool
    ) -> ExposureDecision

    func admitSnapshotExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext,
        sendsToDatadog: Bool,
        allowsExposure: @escaping () -> Bool,
        completion: @escaping (FlagSnapshotExposureDecision) -> Void
    ) -> () -> Void
}

extension ExposureLogging {
    @discardableResult
    func logExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext
    ) -> ExposureDecision {
        logExposure(for: flagKey, assignment: assignment, evaluationContext: evaluationContext, sendsToDatadog: true)
    }
}

internal final class ExposureLogger: ExposureLogging {
    private let dateProvider: any DateProvider
    private let featureScope: any FeatureScope
    private let sendsExposures: Bool
    private let loggedExposures = ExposureTracker()
    private let snapshotAdmissionTimeout: TimeInterval
    private let pendingSnapshots = DispatchSemaphore(value: 128)

    init(
        dateProvider: any DateProvider,
        featureScope: any FeatureScope,
        sendsExposures: Bool = true,
        snapshotAdmissionTimeout: TimeInterval = 5
    ) {
        self.dateProvider = dateProvider
        self.featureScope = featureScope
        self.sendsExposures = sendsExposures
        self.snapshotAdmissionTimeout = snapshotAdmissionTimeout
    }

    @discardableResult
    func logExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext,
        sendsToDatadog: Bool
    ) -> ExposureDecision {
        let decision = record(flagKey, assignment, evaluationContext)
        if decision.shouldSend, sendsExposures, sendsToDatadog {
            featureScope.eventWriteContext { [dateProvider] context, writer in
                Self.write(flagKey, assignment, evaluationContext, date: dateProvider.now.addingTimeInterval(context.serverTimeOffset), to: writer)
            }
        }
        return decision
    }

    func admitSnapshotExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext,
        sendsToDatadog: Bool,
        allowsExposure: @escaping () -> Bool,
        completion: @escaping (FlagSnapshotExposureDecision) -> Void
    ) -> () -> Void {
        guard !(featureScope is NOPFeatureScope), pendingSnapshots.wait(timeout: .now()) == .success else {
            FlagSnapshotExposureDecision.unavailable.deliver(to: completion)
            return {}
        }
        let date = dateProvider.now
        let admission = PendingSnapshotAdmission(timeout: snapshotAdmissionTimeout, capacity: pendingSnapshots) { context, writer in
            guard let context, context.trackingConsent == .granted, allowsExposure() else {
                FlagSnapshotExposureDecision.unavailable.deliver(to: completion)
                return
            }
            let decision = self.record(flagKey, assignment, evaluationContext)
            if decision.shouldSend, let writer {
                Self.write(flagKey, assignment, evaluationContext, date: date.addingTimeInterval(context.serverTimeOffset), to: writer)
            }
            let verdict: FlagSnapshotExposureDecision = decision.isCacheHit ? .duplicate : .admitted
            verdict.deliver(to: completion)
        }
        if sendsToDatadog && sendsExposures {
            featureScope.eventWriteContext { admission.resolve($0, writer: $1) }
        } else {
            featureScope.context { admission.resolve($0, writer: nil) }
        }
        return admission.cancel
    }

    private func record(_ flagKey: String, _ assignment: FlagAssignment, _ context: FlagsEvaluationContext) -> ExposureDecision {
        guard assignment.doLog else {
            return .notAnExposure
        }
        let exposure = ExposureTracker.Exposure(
            targetingKey: context.targetingKey,
            flagKey: flagKey,
            allocationKey: assignment.allocationKey,
            variationKey: assignment.variationKey,
            serialID: assignment.serialID
        )
        return ExposureDecision(isExposure: true, isCacheHit: !loggedExposures.track(exposure))
    }

    private static func write(_ flagKey: String, _ assignment: FlagAssignment, _ context: FlagsEvaluationContext, date: Date, to writer: Writer) {
        let features = assignment.features.values(for: .exposure)
        let event = ExposureEvent(
            timestamp: date.timeIntervalSince1970.dd.toInt64Milliseconds,
            allocation: .init(key: assignment.allocationKey),
            flag: .init(key: flagKey),
            variant: .init(key: assignment.variationKey),
            serialID: assignment.serialID,
            subject: .init(id: context.targetingKey, attributes: context.attributes),
            features: features.isEmpty ? nil : features
        )
        writer.write(value: event)
    }
}

private final class PendingSnapshotAdmission {
    typealias Action = (DatadogContext?, Writer?) -> Void

    private let lock = NSLock()
    private let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    private let capacity: DispatchSemaphore
    private var action: Action?

    init(timeout: TimeInterval, capacity: DispatchSemaphore, action: @escaping Action) {
        self.capacity = capacity
        self.action = action
        // A stopped core can discard the scope block. Keep the deadline independent of its context queue.
        timer.setEventHandler { self.resolve(nil, writer: nil) }
        timer.schedule(deadline: .now() + timeout)
        timer.resume()
    }

    func resolve(_ context: DatadogContext?, writer: Writer?) {
        takeAction()?(context, writer)
    }

    func cancel() {
        _ = takeAction()
    }

    private func takeAction() -> Action? {
        lock.lock()
        defer { lock.unlock() }
        guard let action else {
            return nil
        }
        self.action = nil
        timer.cancel()
        capacity.signal()
        return action
    }
}
