/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import SwiftProtobuf

/// Valid configurations. The corpus corrupts each one in many ways.
public enum Seeds {
    /// The rules response of the browser SDK fixture `rules-v1-wire.json`, as in `RulesConfigurationDecoderTests`.
    static let browser = Data(base64Encoded: "CgQIABAAEgRwcm9kGm0KCXRlc3QtZmxhZxJgCAAQBBoECAAoASIsCgphbGxvY2F0aW9uEAAaDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByABKAEiJgoIZmFsbGJhY2saDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByACIgYSBAoCCAMiAgoAKgJvbioDb2ZmKgJVUyoHY291bnRyeTIEXlVTJDoJCgExCgEyCgEzSgYqBAgAEAJQAA==")!

    /// `DatadogFlags/Protos/fixtures/all-fields.txtpb`, encoded by `protoc`, as in `RulesConfigurationDecoderTests`.
    /// It uses every message, oneof case and enum.
    static let allFields = Data(base64Encoded: "CggIgPfE1QYQexIHc3RhZ2luZxraAQoOYWxsLXZhcmlhdGlvbnMSxwEIAhAFGgIQARoNCAEY/////////+//ARoLCAIhAAAAAAAAwL8aBAgDKAEaBAgEMAAihAEKCHRhcmdldGVkEAAaAgoAGgsSCQoEc2FsdBiQTiJYCgUIABCIJwoDEJBOEAQY/f//////////ASABKh4KBHRlYW0SBmdyb3d0aCoDcnVtKglleHBvc3VyZXMqEQoGd2VpZ2h0GQAAAAAAAOA/KggKBGJldGEgASgBMgkIgMri0AYQ5wciDgoIZmFsbGJhY2siAiADGhwKDXVua25vd24tZW51bXMSCxAqIgcKAWEiAiBNIgIKACIKEggKAggCCgIQACoCb24qA29mZioHY291bnRyeSoCVVMqBHBsYW4qD8O8bsOvY8O2ZMOpLeaXlzINXnVzZXItWzAtOV0rJDoSCgExCgEyCgEzEgRiZXRhEgExQhB7ImVuYWJsZWQiOnRydWV9SgYKBAoCAQJKBRIDCgEDSg8aDQgBEAQZAAAAAAAABEBKBCICGAFKCCoGCAESAgMFShIyEBIEc2FsdBoDAQIDGgH/IAFKBjoECAEQAUoGQgQIARADSgpKCAgBEAIYBCABSg1SCxIBcxgBIAQqAqq7SghaBhICAAEYAVABWgIICGIkNmY5NjE5ZmYtOGI4Ni1kMDExLWI0MmQtMDBjMDRmYzk2NGZm")!

    /// The valid configurations of the corpus, with their names.
    public static let all: [(name: String, bytes: Data)] = [
        ("browser", browser),
        ("all-fields", allFields),
        ("synthetic-20", synthetic(flagCount: 20, seed: 20)),
        ("synthetic-100", synthetic(flagCount: 100, seed: 100)),
    ]

    /// A configuration with `flagCount` flags that uses every message, oneof case and enum, encoded by SwiftProtobuf.
    /// The values come from a generator with a fixed seed, so the bytes are the same on every run.
    static func synthetic(flagCount: Int, seed: UInt64) -> Data {
        var random = SeededGenerator(seed: seed)
        var configuration = ReferenceConfiguration()
        configuration.createdAt = .with { $0.seconds = 1_700_000_000; $0.nanos = 123_000 }
        configuration.environmentName = "synthetic"
        configuration.environmentID = "environment-\(flagCount)"
        configuration.strings = (0..<40).map { "value-\($0)" } + ["", "\u{FC}n\u{EF}c\u{F6}d\u{E9}", "\u{65E5}\u{672C}"]
        configuration.regexes = ["^user-[0-9]+$", ".*@example\\.com$"]
        configuration.jsonStrings = ["{\"enabled\":true}", "[1,2,3]"]
        configuration.versions = [
            .with { $0.components = ["1", "2", "3"]; $0.prerelease = ["beta", "1"] },
            .with { $0.components = ["2", "0"] },
        ]
        configuration.attributes = [
            .with { $0.targetingKey = Google_Protobuf_Empty() },
            .with { $0.attributePath = .with { $0.segments = [.with { $0.objectKeyStringIndex = 3 }, .with { $0.arrayIndex = 0 }] } },
            .with { $0.attributePath = .with { $0.segments = [.with { $0.objectKeyStringIndex = 4 }] } },
        ]
        configuration.conditions = conditions
        configuration.observeFullEvaluationData = true
        configuration.evaluatorParams = .with { $0.maxDependencyDepth = 8 }
        for index in 0..<flagCount {
            configuration.flags["flag-\(index)"] = flag(index: index, random: &random)
        }
        var options = BinaryEncodingOptions()
        options.useDeterministicOrdering = true
        return try! configuration.serializedBytes(options: options)
    }

    private static let conditions: [Datadog_Ffe_Flagging_Ufc_V1_Condition] = [
        .with { $0.all = .with { $0.conditionIndexes = [1, 2] } },
        .with { $0.any = .with { $0.conditionIndexes = [3, 4, 5] } },
        .with { $0.numeric = .with { $0.attributeIndex = 1; $0.comparator = .greaterThanOrEqual; $0.comparand = 18.5 } },
        .with { $0.regex = .with { $0.attributeIndex = 0; $0.regexIndex = 1; $0.negate = true } },
        .with { $0.stringMembership = .with { $0.attributeIndex = 2; $0.stringIndexes = [5, 6, 7] } },
        .with { $0.sha256Membership = .with { $0.attributeIndex = 0; $0.salt = Data("salt".utf8); $0.sha256 = [Data(repeating: 0xAB, count: 32), Data([0x01])] } },
        .with { $0.attributePresence = .with { $0.attributeIndex = 2; $0.expectNull = true } },
        .with { $0.version = .with { $0.attributeIndex = 1; $0.comparator = .lessThan; $0.versionIndex = 1 } },
        .with { $0.stringComparison = .with { $0.attributeIndex = 2; $0.comparator = .contains; $0.stringIndex = 8; $0.negate = true } },
        .with { $0.sha256StringComparison = .with { $0.attributeIndex = 0; $0.salt = Data("s".utf8); $0.comparator = .endsWith; $0.length = 4; $0.sha256 = Data([0xAA, 0xBB]) } },
        .with { $0.flagEvaluationStringMembership = .with { $0.flagKeyStringIndex = 9; $0.variantKeyStringIndexes = [10, 11]; $0.negate = true } },
    ]

    private static func flag(index: Int, random: inout SeededGenerator) -> Datadog_Ffe_Flagging_Ufc_V1_Flag {
        var flag = Datadog_Ffe_Flagging_Ufc_V1_Flag()
        let type = Datadog_Ffe_Flagging_Ufc_V1_VariationType(rawValue: 1 + index % 5)!
        flag.variationType = type
        flag.minimumFeatureLevel = UInt32(index % 3)
        flag.variations = (0..<(2 + index % 3)).map { variation in
            .with {
                $0.keyStringIndex = UInt32(variation)
                switch type {
                case .string: $0.stringValueIndex = UInt32(variation + 12)
                case .integer: $0.integerValue = Int64(variation) * (variation.isMultiple(of: 2) ? -1 : 1) * 1_000_000_007
                case .numeric: $0.numericValue = Double(variation) / 3
                case .boolean: $0.booleanValue = variation.isMultiple(of: 2)
                default: $0.jsonStringIndex = UInt32(variation % 2)
                }
            }
        }
        flag.allocations = (0..<(1 + index % 3)).map { allocation in
            .with {
                $0.key = "allocation-\(index)-\(allocation)"
                if allocation.isMultiple(of: 2) { $0.targetingConditionIndex = UInt32(random.next() % 11) }
                $0.partitionKey = allocation == 1
                    ? [.with { $0.time = Datadog_Ffe_Flagging_Ufc_V1_TimePartitionKey() }]
                    : [.with { $0.shardMd5 = .with { $0.salt = "salt-\(index)"; $0.attributeIndex = 0; $0.totalShards = 10_000 } }]
                $0.splits = [split(index: index, from: 0, to: 5_000, random: &random), split(index: index + 1, from: nil, to: 10_000, random: &random)]
                $0.logExposureEvent = allocation != 1
                if index.isMultiple(of: 4) { $0.randomizationActivatedAt = .with { $0.seconds = 1_710_000_000 + Int64(index) } }
            }
        }
        return flag
    }

    private static func split(index: Int, from: UInt64?, to: UInt64, random: inout SeededGenerator) -> Datadog_Ffe_Flagging_Ufc_V1_Split {
        .with {
            $0.ranges = [.with { range in
                if let from { range.from = from }
                range.to = to
            }]
            $0.variationIndex = UInt32(random.next() % 2)
            if index.isMultiple(of: 3) { $0.serialID = Int32(index % 5) - 2 }
            $0.reason = Datadog_Ffe_Flagging_Ufc_V1_Reason(rawValue: index % 5)!
            if index.isMultiple(of: 2) {
                $0.features = [
                    .with { $0.key = "team"; $0.stringValue = "growth"; $0.destinations = ["rum", "exposures"] },
                    .with { $0.key = "weight"; $0.numberValue = 0.5 },
                    .with { $0.key = "beta"; $0.boolValue = true },
                ]
            }
        }
    }
}

/// SplitMix64: a small generator with a fixed seed, so the corpus is the same on every run and every machine.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
