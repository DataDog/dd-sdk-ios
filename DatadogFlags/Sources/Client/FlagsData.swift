/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

internal struct FlagsData: Equatable, Codable {
    var flags: [String: FlagAssignment]
    /// Plaintext assignments that `flags` cannot hold beside a canonically equivalent key.
    var keySpellings: [FlagKeySpelling]
    var context: FlagsEvaluationContext
    var date: Date
    /// The monotonic time when this process sent the request for the flags (see `FlagsMonotonicClock`).
    /// Never encoded: `nil` for flags loaded from the local cache.
    var requestUptime: TimeInterval? = nil
    /// The monotonic time when the flags reach `expireAfter`, set at install or load. Never encoded.
    var expirationDeadline: TimeInterval? = nil
    /// The monotonic time when the flags reach `staleAfter`, set at install or load. Never encoded.
    var staleDeadline: TimeInterval? = nil
    let obfuscation: FlagKeyObfuscation?
    let flagSelection: CanonicalFlagSelection?
    // Optional so snapshots written before opt-out support remain readable.
    let experimentationOptOutPolicy: ExperimentationOptOut?
    let observeFullEvaluationData: Bool
    /// Served keys whose assignment the SDK cannot parse. Their evaluations report a parse error, not a missing flag.
    /// An earlier reader ignores this field and reports these keys as missing, as it did before.
    var unparsedFlagKeys: [String]
    /// Whether these assignments were downloaded with an assignment token, or kept after an authorization rejection.
    /// `nil` in snapshots written before this field; `refetchAfter` reuses only assignments marked `false`.
    var assignmentAuthorized: Bool?
    /// A hash of the client token, env, site and custom flags endpoint that fetched these assignments.
    /// `nil` in snapshots written before this field; `refetchAfter` reuses only assignments with the current scope.
    var storageScope: String?

    init(
        flags: [String: FlagAssignment],
        context: FlagsEvaluationContext,
        date: Date,
        obfuscation: FlagKeyObfuscation? = nil,
        flagSelection: CanonicalFlagSelection? = nil,
        experimentationOptOutPolicy: ExperimentationOptOut? = nil,
        observeFullEvaluationData: Bool = false,
        keySpellings: [FlagKeySpelling] = [],
        unparsedFlagKeys: [String] = [],
        assignmentAuthorized: Bool? = nil,
        storageScope: String? = nil
    ) {
        self.flags = flags.mapValues { assignment in
            var assignment = assignment
            assignment.observeFullEvaluationData = observeFullEvaluationData
            return assignment
        }
        self.keySpellings = keySpellings.map { spelling in
            var spelling = spelling
            spelling.assignment.observeFullEvaluationData = observeFullEvaluationData
            return spelling
        }
        self.context = context
        self.date = date
        self.obfuscation = obfuscation
        self.flagSelection = flagSelection
        self.experimentationOptOutPolicy = experimentationOptOutPolicy
        self.observeFullEvaluationData = observeFullEvaluationData
        self.unparsedFlagKeys = unparsedFlagKeys
        self.assignmentAuthorized = assignmentAuthorized
        self.storageScope = storageScope
    }

    private enum CodingKeys: String, CodingKey {
        case flags, keySpellings, context, date, obfuscation, flagSelection, experimentationOptOutPolicy, observeFullEvaluationData
        case unparsedFlagKeys, assignmentAuthorized, storageScope
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            flags: try container.decode([String: FlagAssignment].self, forKey: .flags),
            context: try container.decode(FlagsEvaluationContext.self, forKey: .context),
            // A missing, null or invalid request time fails the whole snapshot: the age limits need it.
            date: try container.decode(Date.self, forKey: .date),
            obfuscation: try container.decodeIfPresent(FlagKeyObfuscation.self, forKey: .obfuscation),
            flagSelection: try container.decodeIfPresent(CanonicalFlagSelection.self, forKey: .flagSelection),
            experimentationOptOutPolicy: try container.decodeIfPresent(ExperimentationOptOut.self, forKey: .experimentationOptOutPolicy),
            observeFullEvaluationData: (try? container.decode(Bool.self, forKey: .observeFullEvaluationData)) == true,
            keySpellings: try container.decodeIfPresent([FlagKeySpelling].self, forKey: .keySpellings) ?? [],
            unparsedFlagKeys: try container.decodeIfPresent([String].self, forKey: .unparsedFlagKeys) ?? [],
            assignmentAuthorized: try? container.decodeIfPresent(Bool.self, forKey: .assignmentAuthorized),
            storageScope: try? container.decodeIfPresent(String.self, forKey: .storageScope)
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(flags, forKey: .flags)
        if !keySpellings.isEmpty {
            try container.encode(keySpellings, forKey: .keySpellings)
        }
        try container.encode(context, forKey: .context)
        try container.encode(date, forKey: .date)
        try container.encodeIfPresent(obfuscation, forKey: .obfuscation)
        try container.encodeIfPresent(flagSelection, forKey: .flagSelection)
        try container.encodeIfPresent(experimentationOptOutPolicy, forKey: .experimentationOptOutPolicy)
        try container.encode(observeFullEvaluationData, forKey: .observeFullEvaluationData)
        if !unparsedFlagKeys.isEmpty {
            try container.encode(unparsedFlagKeys, forKey: .unparsedFlagKeys)
        }
        try container.encodeIfPresent(assignmentAuthorized, forKey: .assignmentAuthorized)
        try container.encodeIfPresent(storageScope, forKey: .storageScope)
    }

    /// Every served flag key, including the spellings in `keySpellings`.
    var allFlagKeys: [String] {
        Array(flags.keys) + keySpellings.map(\.key)
    }
}

extension FlagsData: FlagNumericTokenRoot {
    static var flagAssignmentsPath: [String] { ["flags"] }
}
