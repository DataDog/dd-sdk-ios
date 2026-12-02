/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

internal final class ExposureTracker {
    struct Exposure: Hashable {
        let targetingKey: String
        let flagKey: String
        let allocationKey: String
        let variationKey: String
        let serialID: Int?
    }

    private final class ExposureKey: NSObject {
        let targetingKey: String
        let flagKey: Data

        init(_ exposure: Exposure) {
            self.targetingKey = exposure.targetingKey
            self.flagKey = Data(exposure.flagKey.utf8)
        }

        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(targetingKey)
            hasher.combine(flagKey)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? ExposureKey else {
                return false
            }

            return targetingKey == other.targetingKey && flagKey == other.flagKey
        }
    }

    private final class Assignment {
        let allocationKey: String
        let variationKey: String
        let serialID: Int?

        init(_ exposure: Exposure) {
            self.allocationKey = exposure.allocationKey
            self.variationKey = exposure.variationKey
            self.serialID = exposure.serialID
        }

        func isEqual(to other: Assignment) -> Bool {
            allocationKey == other.allocationKey && variationKey == other.variationKey && serialID == other.serialID
        }
    }

    // Keep enough latest assignments for the expected mobile case of 2 subjects x 2,500 flags.
    // Normal flag keys are typically tens of characters, so entry count is easier to reason about
    // than object-size estimates.
    static let defaultCountLimit: Int = 5_000

    struct RecordingConsent: Equatable {
        var revision: UInt64 = 0
        var lastDenial: UInt64?

        var isEnabled: Bool { lastDenial != revision }

        // A newer grant may reach the tracker before an older denial. Carry both revisions to preserve the clear.
        func merging(_ other: Self) -> Self {
            var merged = self
            merged.revision = max(revision, other.revision)
            if let denial = other.lastDenial {
                merged.lastDenial = max(lastDenial ?? denial, denial)
            }
            return merged
        }
    }

    private let assignmentsByExposureKey = NSCache<ExposureKey, Assignment>()
    private let lock: NSLocking
    private var consent = RecordingConsent()

    init(
        countLimit: Int = defaultCountLimit,
        lock: NSLocking = NSLock()
    ) {
        self.lock = lock
        self.assignmentsByExposureKey.countLimit = countLimit
    }

    func apply(_ update: RecordingConsent) {
        lock.lock()
        defer { lock.unlock() }

        let merged = consent.merging(update)
        if merged.lastDenial != consent.lastDenial {
            assignmentsByExposureKey.removeAllObjects()
        }
        consent = merged
    }

    func track(_ exposure: Exposure) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard consent.isEnabled else {
            return true
        }
        let key = ExposureKey(exposure)
        let assignment = Assignment(exposure)
        guard assignmentsByExposureKey.object(forKey: key)?.isEqual(to: assignment) != true else {
            return false
        }

        assignmentsByExposureKey.setObject(assignment, forKey: key)
        return true
    }
}
