/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest

@testable import DatadogFlags

#if targetEnvironment(simulator) || targetEnvironment(macCatalyst) || os(macOS)
private let canReadTheBuildCheckout = true
#else
private let canReadTheBuildCheckout = false
#endif

final class RulesConfigurationDecoderTests: XCTestCase {
    /// The rules response from the browser SDK fixture `rules-v1-wire.json`, so both SDKs decode the same bytes.
    private let browserFixture = Data(base64Encoded: "CgQIABAAEgRwcm9kGm0KCXRlc3QtZmxhZxJgCAAQBBoECAAoASIsCgphbGxvY2F0aW9uEAAaDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByABKAEiJgoIZmFsbGJhY2saDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByACIgYSBAoCCAMiAgoAKgJvbioDb2ZmKgJVUyoHY291bnRyeTIEXlVTJDoJCgExCgEyCgEzSgYqBAgAEAJQAA==")!
    /// `DatadogFlags/Protos/fixtures/all-fields.txtpb`, encoded by `protoc`. It uses every message, oneof case and enum.
    private let allFieldsFixture = Data(base64Encoded: "CggIgPfE1QYQexIHc3RhZ2luZxraAQoOYWxsLXZhcmlhdGlvbnMSxwEIAhAFGgIQARoNCAEY/////////+//ARoLCAIhAAAAAAAAwL8aBAgDKAEaBAgEMAAihAEKCHRhcmdldGVkEAAaAgoAGgsSCQoEc2FsdBiQTiJYCgUIABCIJwoDEJBOEAQY/f//////////ASABKh4KBHRlYW0SBmdyb3d0aCoDcnVtKglleHBvc3VyZXMqEQoGd2VpZ2h0GQAAAAAAAOA/KggKBGJldGEgASgBMgkIgMri0AYQ5wciDgoIZmFsbGJhY2siAiADGhwKDXVua25vd24tZW51bXMSCxAqIgcKAWEiAiBNIgIKACIKEggKAggCCgIQACoCb24qA29mZioHY291bnRyeSoCVVMqBHBsYW4qD8O8bsOvY8O2ZMOpLeaXlzINXnVzZXItWzAtOV0rJDoSCgExCgEyCgEzEgRiZXRhEgExQhB7ImVuYWJsZWQiOnRydWV9SgYKBAoCAQJKBRIDCgEDSg8aDQgBEAQZAAAAAAAABEBKBCICGAFKCCoGCAESAgMFShIyEBIEc2FsdBoDAQIDGgH/IAFKBjoECAEQAUoGQgQIARADSgpKCAgBEAIYBCABSg1SCxIBcxgBIAQqAqq7SghaBhICAAEYAVABWgIICGIkNmY5NjE5ZmYtOGI4Ni1kMDExLWI0MmQtMDBjMDRmYzk2NGZm")!

    func testDecodesBrowserFixture() throws {
        let configuration = try RulesConfigurationDecoder.decode(browserFixture)
        XCTAssertEqual(configuration.environmentName, "prod")
        XCTAssertEqual(configuration.strings, ["on", "off", "US", "country"])
        XCTAssertEqual(configuration.regexes, ["^US$"])
        let flag = try XCTUnwrap(configuration.flags["test-flag"])
        XCTAssertEqual(flag.variationType, .boolean)
        XCTAssertEqual(flag.allocations.map(\.key), ["allocation", "fallback"])
        XCTAssertEqual(flag.allocations.map(\.logExposureEvent), [true, false])
        XCTAssertEqual(flag.allocations.flatMap(\.splits).map(\.serialID), [7, 7])
        XCTAssertEqual(flag.allocations.flatMap(\.splits).map(\.reason), [.targetingMatch, .split])
    }

    func testDecodesTopLevelFieldsAndAttributeReferences() throws {
        let configuration = try RulesConfigurationDecoder.decode(allFieldsFixture)
        XCTAssertEqual(configuration.createdAt?.seconds, 1_790_000_000)
        XCTAssertEqual(configuration.createdAt?.nanos, 123)
        XCTAssertEqual(configuration.environmentName, "staging")
        XCTAssertEqual(configuration.environmentID, "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        XCTAssertTrue(configuration.observeFullEvaluationData)
        XCTAssertEqual(configuration.evaluatorParams?.maxDependencyDepth, 8)
        XCTAssertEqual(configuration.strings, ["on", "off", "country", "US", "plan", "ünïcödé-旗"])
        XCTAssertEqual(configuration.regexes, ["^user-[0-9]+$"])
        XCTAssertEqual(configuration.jsonStrings, ["{\"enabled\":true}"])
        XCTAssertEqual(configuration.versions.map(\.components), [["1", "2", "3"]])
        XCTAssertEqual(configuration.versions.map(\.prerelease), [["beta", "1"]])
        XCTAssertEqual(Set(configuration.flags.keys), ["all-variations", "unknown-enums"])

        let attributes = configuration.attributes.map(\.kind)
        guard attributes.count == 2, case .targetingKey = attributes[0], case .attributePath(let path) = attributes[1] else {
            return XCTFail("Unexpected attributes: \(attributes)")
        }
        XCTAssertEqual(path.segments.map(\.kind), [.objectKeyStringIndex(2), .arrayIndex(0)])
    }

    func testDecodesEveryConditionKind() throws {
        let conditions = try RulesConfigurationDecoder.decode(allFieldsFixture).conditions.map(\.kind)
        guard conditions.count == 11, case .all(let all) = conditions[0], case .any(let any) = conditions[1],
              case .numeric(let numeric) = conditions[2], case .regex(let regex) = conditions[3], case .stringMembership(let membership) = conditions[4],
              case .sha256Membership(let sha256Membership) = conditions[5], case .attributePresence(let presence) = conditions[6], case .version(let version) = conditions[7],
              case .stringComparison(let comparison) = conditions[8], case .sha256StringComparison(let sha256Comparison) = conditions[9],
              case .flagEvaluationStringMembership(let dependency) = conditions[10] else {
            return XCTFail("Unexpected conditions: \(conditions)")
        }
        XCTAssertEqual(all.conditionIndexes, [1, 2])
        XCTAssertEqual(any.conditionIndexes, [3])
        XCTAssertEqual(numeric.comparator, .greaterThanOrEqual)
        XCTAssertEqual(numeric.comparand, 2.5)
        XCTAssertEqual(regex.regexIndex, 0)
        XCTAssertEqual(membership.stringIndexes, [3, 5])
        XCTAssertEqual(sha256Membership.salt, Data("salt".utf8))
        XCTAssertEqual(sha256Membership.sha256, [Data([0x01, 0x02, 0x03]), Data([0xFF])])
        XCTAssertTrue(presence.expectNull)
        XCTAssertEqual(version.comparator, .lessThan)
        XCTAssertEqual(version.versionIndex, 0)
        XCTAssertEqual(comparison.comparator, .endsWith)
        XCTAssertEqual(comparison.stringIndex, 4)
        XCTAssertEqual(sha256Comparison.salt, Data("s".utf8))
        XCTAssertEqual(sha256Comparison.comparator, .startsWith)
        XCTAssertEqual(sha256Comparison.length, 4)
        XCTAssertEqual(sha256Comparison.sha256, Data([0xAA, 0xBB]))
        XCTAssertEqual(dependency.flagKeyStringIndex, 0)
        XCTAssertEqual(dependency.variantKeyStringIndexes, [0, 1])
        // The fields that several kinds share, in condition order.
        let attributeIndexes = [numeric.attributeIndex, regex.attributeIndex, membership.attributeIndex, sha256Membership.attributeIndex, presence.attributeIndex, version.attributeIndex, comparison.attributeIndex, sha256Comparison.attributeIndex]
        XCTAssertEqual(attributeIndexes, [1, 0, 1, 0, 1, 1, 1, 0])
        let negates = [regex.negate, membership.negate, sha256Membership.negate, comparison.negate, sha256Comparison.negate, dependency.negate]
        XCTAssertEqual(negates, [true, false, true, true, false, true])
    }

    func testDecodesEveryVariationValue() throws {
        let flag = try XCTUnwrap(RulesConfigurationDecoder.decode(allFieldsFixture).flags["all-variations"])
        XCTAssertEqual(flag.minimumFeatureLevel, 2)
        XCTAssertEqual(flag.variationType, .json)
        XCTAssertEqual(flag.variations.map(\.keyStringIndex), [0, 1, 2, 3, 4])
        XCTAssertEqual(
            flag.variations.map(\.value),
            [.stringValueIndex(1), .integerValue(-9_007_199_254_740_993), .numericValue(-0.125), .booleanValue(true), .jsonStringIndex(0)]
        )
    }

    func testDecodesAllocationsAndSplits() throws {
        let allocations = try XCTUnwrap(RulesConfigurationDecoder.decode(allFieldsFixture).flags["all-variations"]).allocations
        XCTAssertEqual(allocations.map(\.key), ["targeted", "fallback"])
        XCTAssertEqual(allocations.map(\.targetingConditionIndex), [0, nil])
        XCTAssertEqual(allocations.map(\.logExposureEvent), [true, false])
        XCTAssertEqual(allocations.map(\.randomizationActivatedAt?.seconds), [1_780_000_000, nil])
        XCTAssertEqual(allocations.map(\.randomizationActivatedAt?.nanos), [999, nil])
        let partitionKey = allocations.first?.partitionKey.map(\.kind) ?? []
        guard partitionKey.count == 2, case .time = partitionKey[0], case .shardMD5(let shard) = partitionKey[1] else {
            return XCTFail("Unexpected partition key: \(partitionKey)")
        }
        XCTAssertEqual(shard.salt, "salt")
        XCTAssertEqual(shard.attributeIndex, 0)
        XCTAssertEqual(shard.totalShards, 10_000)
        let splits = allocations.flatMap(\.splits)
        XCTAssertEqual(splits.map(\.variationIndex), [4, 0])
        XCTAssertEqual(splits.map(\.serialID), [-3, nil])
        XCTAssertEqual(splits.map(\.reason), [.targetingMatch, .static])
        let split = try XCTUnwrap(splits.first)
        XCTAssertEqual(split.ranges.map(\.from), [0, nil])
        XCTAssertEqual(split.ranges.map(\.to), [5_000, 10_000])
        XCTAssertEqual(split.features.map(\.key), ["team", "weight", "beta"])
        XCTAssertEqual(split.features.map(\.value), [.stringValue("growth"), .numberValue(0.5), .boolValue(true)])
        XCTAssertEqual(split.features.map(\.destinations), [["rum", "exposures"], [], []])
    }

    func testKeepsUnknownEnumValues() throws {
        let flag = try XCTUnwrap(RulesConfigurationDecoder.decode(allFieldsFixture).flags["unknown-enums"])
        XCTAssertEqual(flag.variationType, UFCVariationType(rawValue: 42))
        XCTAssertEqual(flag.allocations.flatMap(\.splits).map(\.reason), [UFCReason(rawValue: 77)])
    }

    func testDecodesTheIndexesThatAreZeroInTheAllFieldsFixture() throws {
        // Protobuf does not encode a scalar field that is 0. So the fixture cannot show that the decoder reads these fields.
        func decode<M: UFCMessage>(_: M.Type, _ bytes: [UInt8]) throws -> M { try bytes.withUnsafeBytes { try M($0) } }
        let regex = try decode(UFCRegexCondition.self, field(1, varint: 7) + field(2, varint: 9))
        XCTAssertEqual(regex.attributeIndex, 7)
        XCTAssertEqual(regex.regexIndex, 9)
        XCTAssertEqual(try decode(UFCVersionCondition.self, field(3, varint: 11)).versionIndex, 11)
        XCTAssertEqual(try decode(UFCFlagEvaluationStringMembershipCondition.self, field(1, varint: 13)).flagKeyStringIndex, 13)
        XCTAssertEqual(try decode(UFCMD5ShardPartitionKey.self, field(2, varint: 15)).attributeIndex, 15)
        XCTAssertEqual(try decode(UFCSHA256MembershipCondition.self, field(1, varint: 17)).attributeIndex, 17)
        XCTAssertEqual(try decode(UFCSHA256StringComparisonCondition.self, field(1, varint: 19)).attributeIndex, 19)
    }

    func testSkipsUnknownFieldsOfEveryWireType() throws {
        // Fields 1000 to 1004, unknown to the schema: a varint, a fixed64, 3 length-delimited bytes, a fixed32 and a group.
        let unknownFields: [UInt8] = [0xC0, 0x3E, 0x01, 0xC9, 0x3E, 1, 2, 3, 4, 5, 6, 7, 8, 0xD2, 0x3E, 0x03, 1, 2, 3, 0xDD, 0x3E, 1, 2, 3, 4]
            + [0xE3, 0x3E, 0x08, 0x01, 0xE4, 0x3E]
        let configuration = try RulesConfigurationDecoder.decode(browserFixture + unknownFields)
        XCTAssertEqual(configuration.environmentName, "prod")
        XCTAssertEqual(Array(configuration.flags.keys), ["test-flag"])
        XCTAssertEqual(configuration.strings, ["on", "off", "US", "country"])
    }

    func testDecodesEmptyDataAndRejectsTruncatedData() throws {
        let empty = try RulesConfigurationDecoder.decode(Data())
        XCTAssertTrue(empty.flags.isEmpty)
        XCTAssertNil(empty.createdAt)
        // Field 1 declares 5 bytes, but only 1 byte follows.
        XCTAssertThrowsError(try RulesConfigurationDecoder.decode(Data([0x0A, 0x05, 0x01]))) { error in
            XCTAssertEqual(error as? RulesConfigurationDecodingError, .invalidData)
        }
    }

    // MARK: - proto3 merge

    /// A length-delimited field (wire type 2) with a field number below 16. The length is a varint.
    private func field(_ number: UInt8, _ body: [UInt8]) -> [UInt8] {
        var length: [UInt8] = []
        var rest = body.count
        repeat {
            length.append(UInt8(rest & 0x7F) | (rest > 0x7F ? 0x80 : 0))
            rest >>= 7
        } while rest > 0
        return [number << 3 | 2] + length + body
    }
    /// A varint field (wire type 0) with a field number below 16 and a value below 128.
    private func field(_ number: UInt8, varint value: UInt8) -> [UInt8] { [number << 3, value] }

    func testMergesASingularMessageThatAppearsTwice() throws {
        // `created_at` (1) and `evaluator_params` (11) appear twice. The second occurrence adds its fields to the first one.
        let bytes = field(1, field(1, varint: 5)) + field(11, field(1, varint: 3)) + field(1, field(2, varint: 7)) + field(11, [])
        let configuration = try RulesConfigurationDecoder.decode(Data(bytes))
        XCTAssertEqual(configuration.createdAt?.seconds, 5)
        XCTAssertEqual(configuration.createdAt?.nanos, 7)
        XCTAssertEqual(configuration.evaluatorParams?.maxDependencyDepth, 3)
    }

    func testMergesTheSameOneofCaseAndReplacesAnotherCase() throws {
        // Condition 0 is `all` (1) twice: the indexes append. Condition 1 is `all`, `any` (2), then `all` again: it starts over.
        let conditions = field(9, field(1, field(1, varint: 1)) + field(1, field(1, varint: 2)))
            + field(9, field(1, field(1, varint: 1)) + field(2, field(1, varint: 2)) + field(1, field(1, varint: 3)))
        // The attribute is `attribute_path` (2) twice: the segments append.
        let attribute = field(4, field(2, field(1, field(1, varint: 4))) + field(2, field(1, field(2, varint: 5))))
        let configuration = try RulesConfigurationDecoder.decode(Data(conditions + attribute))

        guard configuration.conditions.count == 2, case .all(let first) = configuration.conditions[0].kind,
              case .all(let second) = configuration.conditions[1].kind, case .attributePath(let path)? = configuration.attributes.first?.kind else {
            return XCTFail("Unexpected configuration: \(configuration)")
        }
        XCTAssertEqual(first.conditionIndexes, [1, 2])
        XCTAssertEqual(second.conditionIndexes, [3])
        XCTAssertEqual(path.segments.map(\.kind), [.objectKeyStringIndex(4), .arrayIndex(5)])
    }

    func testMergesNestedMessagesOfAFlag() throws {
        // One allocation with `randomization_activated_at` (6) twice, and one partition key with `shard_md5` (2) twice.
        let partitionKey = field(3, field(2, field(1, Array("s".utf8))) + field(2, field(3, varint: 9)))
        let allocation = field(6, field(1, varint: 1)) + field(6, field(2, varint: 2)) + partitionKey
        let entry = field(3, field(1, Array("f".utf8)) + field(2, field(4, allocation)))
        let decoded = try XCTUnwrap(RulesConfigurationDecoder.decode(Data(entry)).flags["f"]?.allocations.first)

        XCTAssertEqual(decoded.randomizationActivatedAt?.seconds, 1)
        XCTAssertEqual(decoded.randomizationActivatedAt?.nanos, 2)
        guard decoded.partitionKey.count == 1, case .shardMD5(let shard)? = decoded.partitionKey.first?.kind else {
            return XCTFail("Unexpected partition key: \(decoded.partitionKey)")
        }
        XCTAssertEqual(shard.salt, "s")
        XCTAssertEqual(shard.totalShards, 9)
    }

    func testMergesAMapValueOnlyInsideOneEntry() throws {
        // In one entry, the value (2) appears twice and merges. A later entry with the same key replaces the whole entry.
        let key = field(1, Array("f".utf8))
        let entry = field(3, key + field(2, field(1, varint: 1)) + field(2, field(2, varint: 2)))
        let merged = try XCTUnwrap(RulesConfigurationDecoder.decode(Data(entry)).flags["f"])
        XCTAssertEqual(merged.minimumFeatureLevel, 1)
        XCTAssertEqual(merged.variationType, .integer)

        let replaced = try XCTUnwrap(RulesConfigurationDecoder.decode(Data(entry + field(3, key + field(2, field(2, varint: 3))))).flags["f"])
        XCTAssertEqual(replaced.minimumFeatureLevel, 0)
        XCTAssertEqual(replaced.variationType, .numeric)
    }

    func testDecodesAMissingMapKeyOrValueAsItsDefault() throws {
        // As in SwiftProtobuf, an entry without a key has the key "", and an entry without a value has an empty flag.
        let empty = try RulesConfigurationDecoder.decode(Data(field(3, [])))
        XCTAssertEqual(Set(empty.flags.keys), [""])
        XCTAssertEqual(empty.flags[""]?.minimumFeatureLevel, 0)
        XCTAssertEqual(empty.flags[""]?.variationType, .unspecified)
        XCTAssertEqual(empty.flags[""]?.variations.count, 0)

        let keyOnly = try RulesConfigurationDecoder.decode(Data(field(3, field(1, Array("f".utf8)))))
        XCTAssertEqual(Set(keyOnly.flags.keys), ["f"])
        XCTAssertEqual(keyOnly.flags["f"]?.minimumFeatureLevel, 0)

        let valueOnly = try RulesConfigurationDecoder.decode(Data(field(3, field(2, field(1, varint: 7)))))
        XCTAssertEqual(Set(valueOnly.flags.keys), [""])
        XCTAssertEqual(valueOnly.flags[""]?.minimumFeatureLevel, 7)
    }

    func testMergesAMessageSplitOverManyOccurrencesInLinearTime() throws {
        // Each message below appears many times with one item, and each occurrence merges into the current value.
        // A merge that copied the items of the current value would make the time quadratic: about 10 seconds for each
        // input below in a debug build, instead of some milliseconds.
        func repeated(_ bytes: [UInt8], _ count: Int) -> [UInt8] {
            var result: [UInt8] = []
            for _ in 0..<count {
                result += bytes
            }
            return result
        }
        func decodeQuickly(_ bytes: [UInt8], _ name: String) throws -> RulesConfiguration {
            let start = Date()
            let configuration = try RulesConfigurationDecoder.decode(Data(bytes))
            XCTAssertLessThan(Date().timeIntervalSince(start), 1, "The \(name) takes too long to decode")
            return configuration
        }
        // The value (2) of one map entry, with one allocation (4) each time.
        let mapValue = field(3, field(1, Array("f".utf8)) + repeated(field(2, field(4, [])), 30_000))
        XCTAssertEqual(try decodeQuickly(mapValue, "map value").flags["f"]?.allocations.count, 30_000)

        // The `sha256_membership` case (6) of one condition, with one 32-byte hash (3) each time.
        let condition = field(9, repeated(field(6, field(3, [UInt8](repeating: 0xAB, count: 32))), 30_000))
        guard case .sha256Membership(let membership)? = try decodeQuickly(condition, "condition").conditions.first?.kind else {
            return XCTFail("The condition is not a SHA-256 membership")
        }
        XCTAssertEqual(membership.sha256.count, 30_000)

        // The `attribute_path` case (2) of one attribute, with one segment (1) each time.
        // A segment is small and fast to copy, so this input has more of them.
        let attribute = field(4, repeated(field(2, field(1, [])), 150_000))
        guard case .attributePath(let path)? = try decodeQuickly(attribute, "attribute path").attributes.first?.kind else {
            return XCTFail("The attribute is not an attribute path")
        }
        XCTAssertEqual(path.segments.count, 150_000)
    }

    func testSkipsAWrongWireTypeWithoutClearingTheCurrentMessage() throws {
        // Between two parts of each message, its field (and, for the condition, another oneof case) comes as a varint.
        // The decoder skips these fields, so the two parts still merge.
        let condition = field(9, field(1, field(1, varint: 1)) + field(1, varint: 7) + field(2, varint: 8) + field(1, field(1, varint: 2)))
        let attribute = field(4, field(2, field(1, field(1, varint: 4))) + field(2, varint: 7) + field(2, field(1, field(2, varint: 5))))
        let entry = field(3, field(1, Array("f".utf8)) + field(2, field(1, varint: 1)) + field(2, varint: 7) + field(2, field(2, varint: 2)))
        let configuration = try RulesConfigurationDecoder.decode(Data(condition + attribute + entry))

        guard case .all(let operands)? = configuration.conditions.first?.kind,
              case .attributePath(let path)? = configuration.attributes.first?.kind else {
            return XCTFail("A field with the wrong wire type changed the oneof case: \(configuration)")
        }
        XCTAssertEqual(operands.conditionIndexes, [1, 2])
        XCTAssertEqual(path.segments.map(\.kind), [.objectKeyStringIndex(4), .arrayIndex(5)])
        XCTAssertEqual(configuration.flags["f"]?.minimumFeatureLevel, 1)
        XCTAssertEqual(configuration.flags["f"]?.variationType, .integer)
    }

    func testDecodesConcatenatedConfigurationsAsOneMergedConfiguration() throws {
        // Protobuf defines the merge of two messages as the decoding of their concatenated bytes.
        let browser = try RulesConfigurationDecoder.decode(browserFixture)
        let allFields = try RulesConfigurationDecoder.decode(allFieldsFixture)
        let merged = try RulesConfigurationDecoder.decode(browserFixture + allFieldsFixture)
        XCTAssertEqual(merged.environmentName, allFields.environmentName)
        XCTAssertEqual(merged.createdAt?.seconds, allFields.createdAt?.seconds)
        XCTAssertEqual(merged.strings, browser.strings + allFields.strings)
        XCTAssertEqual(merged.conditions.count, browser.conditions.count + allFields.conditions.count)
        XCTAssertEqual(Set(merged.flags.keys), Set(browser.flags.keys).union(allFields.flags.keys))
    }

    // MARK: - Malformed data

    func testAcceptsAndRejectsTheSameBytesAsSwiftProtobuf() throws {
        // The shared decoding vectors of ffe-system-test-data. The expected outcome of each vector is the outcome of
        // SwiftProtobuf 1.41.0. A physical device cannot read the build machine's checkout through `#filePath`.
        try XCTSkipUnless(canReadTheBuildCheckout, "The decoding vectors load from the build machine's checkout")
        // The vectors are git-ignored and fetched by `make feature-flags-fixtures-pull`, at the commit pinned in
        // `ci/feature-flags-precomputed-fixtures.json`.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Rules
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DatadogFlags
            .appendingPathComponent("Fixtures/ufc-protobuf-decoding")
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("SOURCE.json").path) else {
            return XCTFail("The shared decoding vectors are missing. Run `make feature-flags-fixtures-pull`.")
        }
        let vectors = try JSONDecoder().decode(DecodingVectors.self, from: Data(contentsOf: root.appendingPathComponent("decoding-vectors.json")))
        XCTAssertFalse(vectors.cases.isEmpty)
        for vector in vectors.cases {
            let bytes = try XCTUnwrap(Data(hex: vector.input), "\(vector.name): the input is not hex")
            let decoded = try? RulesConfigurationDecoder.decode(bytes)
            XCTAssertEqual(decoded == nil ? "rejected" : "accepted", vector.expected.outcome, vector.name)
        }
    }

    func testCountsNestedMessagesButNotMapEntriesInTheDepthLimit() throws {
        // The configuration, the flag, the allocation and its timestamp are 4 levels. As in SwiftProtobuf, the map entry
        // is not a level. So the timestamp can hold 96 nested groups (field 15) before the limit of 100 levels.
        func groups(_ depth: Int) -> [UInt8] { [UInt8](repeating: 0x7B, count: depth) + [UInt8](repeating: 0x7C, count: depth) }
        func configuration(_ depth: Int) -> Data { Data(field(3, field(2, field(4, field(6, groups(depth)))))) }
        XCTAssertNoThrow(try RulesConfigurationDecoder.decode(configuration(96)))
        XCTAssertThrowsError(try RulesConfigurationDecoder.decode(configuration(97))) {
            XCTAssertEqual($0 as? RulesConfigurationDecodingError, .invalidData)
        }
        // A group gives its level back at its end tag, so two runs of 99 nested groups fit in one message.
        XCTAssertNoThrow(try (groups(99) + groups(99)).withUnsafeBytes { try UFCTimestamp($0) })
    }

    func testCorruptedDataNeverCrashes() {
        // Deterministic random corruption: each result must be a configuration or an error, never a crash or a hang.
        var state: UInt64 = 42
        func next() -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33)
        }
        var rejected = 0
        for round in 0..<3_000 {
            var bytes = [UInt8](round.isMultiple(of: 2) ? allFieldsFixture : browserFixture)
            for _ in 0...(next() % 3) {
                bytes[next() % bytes.count] = UInt8(truncatingIfNeeded: next())
            }
            if next() % 5 == 0 {
                bytes.removeLast(1 + next() % 10)
            }
            rejected += (try? RulesConfigurationDecoder.decode(Data(bytes))) == nil ? 1 : 0
        }
        XCTAssertGreaterThan(rejected, 0)
    }

    // MARK: - Shared vectors

    /// `ufc-protobuf-decoding/decoding-vectors.json` of ffe-system-test-data.
    private struct DecodingVectors: Decodable {
        struct Case: Decodable {
            struct Expected: Decodable { let outcome: String }
            let name: String
            let input: String
            let expected: Expected
        }
        let cases: [Case]
    }
}

private extension Data {
    /// The bytes of a lowercase hex string, or `nil` if the string is not hex.
    init?(hex: String) {
        guard hex.count.isMultiple(of: 2) else {
            return nil
        }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else {
                return nil
            }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}
