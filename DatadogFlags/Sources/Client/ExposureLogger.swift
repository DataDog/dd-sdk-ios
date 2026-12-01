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
    private let admissions: SnapshotAdmissions

    init(
        dateProvider: any DateProvider,
        featureScope: any FeatureScope,
        sendsExposures: Bool = true,
        snapshotAdmissionTimeout: TimeInterval = 5,
        admissions: SnapshotAdmissions = SnapshotAdmissions()
    ) {
        self.dateProvider = dateProvider
        self.featureScope = featureScope
        self.sendsExposures = sendsExposures
        self.snapshotAdmissionTimeout = snapshotAdmissionTimeout
        self.admissions = admissions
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
                writer.write(value: Self.event(flagKey, assignment, evaluationContext, date: dateProvider.now.addingTimeInterval(context.serverTimeOffset)))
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
        let date = dateProvider.now
        let work: SnapshotAdmissions.Work = { [loggedExposures] context, writer, isActive in
            guard context.trackingConsent == .granted, allowsExposure() else {
                return .unavailable
            }
            return loggedExposures.admit(Self.exposure(flagKey, assignment, evaluationContext)) {
                guard isActive() else {
                    return false
                }
                if let writer {
                    guard let writer = writer as? SubmissionReportingWriter else {
                        return false
                    }
                    let event = Self.event(flagKey, assignment, evaluationContext, date: date.addingTimeInterval(context.serverTimeOffset))
                    guard writer.submit(value: event) else {
                        return false
                    }
                }
                return true
            }
        }
        guard !(featureScope is NOPFeatureScope),
              let id = admissions.register(capacity: pendingSnapshots, timeout: snapshotAdmissionTimeout, work: work, completion: completion) else {
            FlagSnapshotExposureDecision.unavailable.deliver(to: completion)
            return {}
        }
        if sendsToDatadog && sendsExposures {
            featureScope.eventWriteContext { [admissions] context, writer in admissions.run(id, context: context, writer: writer) }
        } else {
            featureScope.context { [admissions] context in admissions.run(id, context: context, writer: nil) }
        }
        return { [admissions] in admissions.finish(id, with: nil) }
    }

    private func record(_ flagKey: String, _ assignment: FlagAssignment, _ context: FlagsEvaluationContext) -> ExposureDecision {
        guard assignment.doLog else {
            return .notAnExposure
        }
        return ExposureDecision(isExposure: true, isCacheHit: !loggedExposures.track(Self.exposure(flagKey, assignment, context)))
    }

    private static func exposure(_ flagKey: String, _ assignment: FlagAssignment, _ context: FlagsEvaluationContext) -> ExposureTracker.Exposure {
        ExposureTracker.Exposure(
            targetingKey: context.targetingKey,
            flagKey: flagKey,
            allocationKey: assignment.allocationKey,
            variationKey: assignment.variationKey,
            serialID: assignment.serialID
        )
    }

    private static func event(_ flagKey: String, _ assignment: FlagAssignment, _ context: FlagsEvaluationContext, date: Date) -> ExposureEvent {
        let features = assignment.features.values(for: .exposure)
        return ExposureEvent(
            timestamp: date.timeIntervalSince1970.dd.toInt64Milliseconds,
            allocation: .init(key: assignment.allocationKey),
            flag: .init(key: flagKey),
            variant: .init(key: assignment.variationKey),
            serialID: assignment.serialID,
            subject: .init(id: context.targetingKey, attributes: context.attributes),
            features: features.isEmpty ? nil : features
        )
    }
}

internal final class SnapshotAdmissions {
    typealias Work = (DatadogContext, Writer?, () -> Bool) -> FlagSnapshotExposureDecision

    private final class Ticket {
        let id = UUID()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        let capacity: DispatchSemaphore
        var work: Work?
        let completion: (FlagSnapshotExposureDecision) -> Void

        init(capacity: DispatchSemaphore, work: @escaping Work, completion: @escaping (FlagSnapshotExposureDecision) -> Void) {
            self.capacity = capacity
            self.work = work
            self.completion = completion
        }

        func release(with decision: FlagSnapshotExposureDecision?) {
            timer.cancel()
            capacity.signal()
            decision?.deliver(to: completion)
        }
    }

    private let lock = NSLock()
    private var closed = false
    private var tickets: [UUID: Ticket] = [:]

    func register(
        capacity: DispatchSemaphore,
        timeout: TimeInterval,
        work: @escaping Work,
        completion: @escaping (FlagSnapshotExposureDecision) -> Void
    ) -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        guard !closed, capacity.wait(timeout: .now()) == .success else {
            return nil
        }
        let ticket = Ticket(capacity: capacity, work: work, completion: completion)
        let id = ticket.id
        tickets[id] = ticket
        ticket.timer.setEventHandler { self.finish(id, with: .unavailable, onlyIfUnclaimed: true) }
        ticket.timer.schedule(deadline: .now() + timeout)
        ticket.timer.resume()
        return id
    }

    func run(_ id: UUID, context: DatadogContext, writer: Writer?) {
        lock.lock()
        let work = tickets[id]?.work
        tickets[id]?.work = nil
        tickets[id]?.timer.cancel()
        lock.unlock()
        guard let work else {
            return
        }
        let decision = work(context, writer) { self.isActive(id) }
        finish(id, with: decision)
    }

    private func isActive(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return tickets[id] != nil
    }

    func finish(_ id: UUID, with decision: FlagSnapshotExposureDecision?, onlyIfUnclaimed: Bool = false) {
        lock.lock()
        let ticket = onlyIfUnclaimed && tickets[id]?.work == nil ? nil : tickets.removeValue(forKey: id)
        lock.unlock()
        ticket?.release(with: decision)
    }

    func close() {
        lock.lock()
        closed = true
        let outstanding = tickets
        tickets.removeAll()
        lock.unlock()
        outstanding.values.forEach { $0.release(with: .unavailable) }
    }
}
