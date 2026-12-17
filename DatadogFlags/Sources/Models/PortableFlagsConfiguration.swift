/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// A detached precomputed snapshot. Parsing does not initialize Flags or perform any I/O.
internal struct PortableFlagsConfiguration {
    enum Failure: Error {
        case invalidEnvelope
        case invalidPrecomputed
        /// The configuration has only a rules entry, which this reader does not decode yet.
        case unsupportedRules
    }

    /// The `failedFlags` message of a flag whose assignment is not valid, as in the browser.
    static let invalidFlagMessage = "Invalid precomputed flag configuration"
    /// The `failedFlags` message of a flag whose `flagEvaluationErrors` record is not valid, as in the browser.
    static let invalidEvaluationErrorMessage = "Invalid precomputed flag evaluation error"

    /// A flag that the server could not evaluate: a valid record of `flagEvaluationErrors`. As in the browser,
    /// a read of this flag returns the default value with reason `ERROR` and this error code.
    struct EvaluationError: Equatable {
        /// The server's error code. The browser accepts only `GENERAL` in a valid record.
        let errorCode: String
        let errorMessage: String?
    }

    /// One entry of `dependencyEvaluations`: a flag that the server evaluated as a prerequisite of another flag.
    enum DependencyEvaluation: Equatable {
        /// `isPresentInAssignment` tells if the dependency is on the path of the selected assignment.
        case evaluated(flagKey: String, isPresentInAssignment: Bool)
        case failed(flagKey: String, errorCode: String, errorMessage: String?)
    }

    struct Precomputed: Codable {
        let response: String
        /// The context that the configuration was computed for. It never contains `dd_assignment_token`.
        let context: [String: AnyValue]?
        let fetchedAt: Double?
        let etag: String?
        /// Read a flag with `assignment(forExactKey:)` and `failureDescription(forExactKey:)`, which match the key byte for byte.
        let assignments: FlagAssignmentsResponse
        /// The valid records of `flagEvaluationErrors`, by the UTF-8 bytes of the flag key (a salted hash in an encoded
        /// configuration). Swift `String` equality treats canonically equivalent keys such as `caf\u{00E9}` and
        /// `cafe\u{0301}` as equal, but the browser and the network parser keep them apart.
        let evaluationErrors: [Data: EvaluationError]
        /// The UTF-8 bytes of the keys of the `flagEvaluationErrors` records that are not valid. These flags are also in
        /// `failedFlags`. Check this set, not the message, to tell an invalid error record from an invalid assignment.
        let invalidEvaluationErrorKeys: Set<Data>
        /// The `dependencyEvaluations` of each flag and error record that has some, by the UTF-8 bytes of the flag key.
        let dependencyEvaluations: [Data: [DependencyEvaluation]]

        private enum CodingKeys: String, CodingKey {
            case response, context, fetchedAt, etag
        }

        /// Builds an entry from a response body, with the same checks as when the entry is read from a string.
        /// - Throws: `Failure.invalidPrecomputed`, and no other error, if a check fails.
        init(response: String, context: [String: AnyValue]?, fetchedAt: Double?, etag: String?) throws {
            if let targetingKey = context?["targetingKey"] {
                guard case .string = targetingKey else { throw Failure.invalidPrecomputed }
            }
            if let fetchedAt, !fetchedAt.isFinite { throw Failure.invalidPrecomputed }
            // A context that a string cannot hold would save but not reload.
            if let context, !Self.fitsInString(context) { throw Failure.invalidPrecomputed }
            // Deep nesting can overflow the stack of the recursive decoders, so reject it before decoding.
            guard PortableFlagsConfiguration.nestingDepth(response) <= PortableFlagsConfiguration.maxNestingDepth else {
                throw Failure.invalidPrecomputed
            }
            let parsed: ParsedResponse
            do {
                parsed = try Self.decodeResponse(response)
            } catch {
                throw Failure.invalidPrecomputed
            }
            self.response = response
            // The assignment token is a credential. The browser removes it before it saves a context.
            self.context = context?.filter { $0.key != AssignmentAuthorization.contextAttribute }
            self.fetchedAt = fetchedAt
            self.etag = etag
            self.assignments = parsed.assignments
            self.evaluationErrors = parsed.evaluationErrors
            self.invalidEvaluationErrorKeys = parsed.invalidEvaluationErrorKeys
            self.dependencyEvaluations = parsed.dependencyEvaluations
        }

        /// True when a portable configuration string can hold `context`. The reader rejects a string nested deeper than
        /// `maxNestingDepth`, and the envelope, the entry and the context add 3 levels.
        static func fitsInString(_ context: [String: AnyValue]) -> Bool {
            let limit = PortableFlagsConfiguration.maxNestingDepth - 3
            return !context.values.contains { PortableFlagsConfiguration.isNested($0, deeperThan: limit) }
        }

        /// The valid `flagEvaluationErrors` record served under the exact bytes of `key`.
        func evaluationError(for key: String) -> EvaluationError? {
            evaluationErrors[Data(key.utf8)]
        }

        /// True when the `flagEvaluationErrors` record served under the exact bytes of `key` is not valid.
        func hasInvalidEvaluationError(_ key: String) -> Bool {
            invalidEvaluationErrorKeys.contains(Data(key.utf8))
        }

        /// The `dependencyEvaluations` of the flag or error record served under the exact bytes of `key`.
        func dependencyEvaluations(of key: String) -> [DependencyEvaluation] {
            dependencyEvaluations[Data(key.utf8)] ?? []
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(
                response: container.decode(String.self, forKey: .response),
                context: container.contains(.context) ? container.decode([String: AnyValue].self, forKey: .context) : nil,
                fetchedAt: container.contains(.fetchedAt) ? container.decode(Double.self, forKey: .fetchedAt) : nil,
                etag: container.contains(.etag) ? container.decode(String.self, forKey: .etag) : nil
            )
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(response, forKey: .response)
            // Like `JSON.stringify` in the browser, write NaN and infinite numbers as `null` instead of failing.
            try container.encodeIfPresent(context?.mapValues(Self.jsonSafe), forKey: .context)
            try container.encodeIfPresent(fetchedAt, forKey: .fetchedAt)
            try container.encodeIfPresent(etag, forKey: .etag)
        }

        private static func jsonSafe(_ value: AnyValue) -> AnyValue {
            switch value {
            case .double(let number) where !number.isFinite: return .null
            case .array(let values): return .array(values.map(jsonSafe))
            case .dictionary(let values): return .dictionary(values.mapValues(jsonSafe))
            default: return value
            }
        }

        private struct ParsedResponse {
            let assignments: FlagAssignmentsResponse
            let evaluationErrors: [Data: EvaluationError]
            let invalidEvaluationErrorKeys: Set<Data>
            let dependencyEvaluations: [Data: [DependencyEvaluation]]
        }

        /// The attributes of a response other than `flags` and `flagEvaluationErrors`. The codec reads each flag and each
        /// error record from its own bytes instead, so that every key keeps its spelling, and a value that does not decode,
        /// such as a number that does not fit in a `Double`, fails only that flag or record. As in the browser, its siblings
        /// stay usable.
        private struct Payload: Decodable {
            let attributes: [String: AnyValue]
            let hasEvaluationErrors: Bool

            init(from decoder: Decoder) throws {
                let flagsKey: DynamicCodingKey = "flags", errorsKey: DynamicCodingKey = "flagEvaluationErrors"
                let container = try decoder.container(keyedBy: DynamicCodingKey.self)
                    .nestedContainer(keyedBy: DynamicCodingKey.self, forKey: "data")
                    .nestedContainer(keyedBy: DynamicCodingKey.self, forKey: "attributes")
                var attributes: [String: AnyValue] = [:]
                for key in container.allKeys where key != flagsKey && key != errorsKey {
                    attributes[key.stringValue] = try container.decode(AnyValue.self, forKey: key)
                }
                self.attributes = attributes
                _ = try container.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: flagsKey)
                // A present `flagEvaluationErrors` must be an object, also when it is `null`.
                hasEvaluationErrors = container.contains(errorsKey)
                if hasEvaluationErrors {
                    _ = try container.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: errorsKey)
                }
            }
        }

        /// The members of a flag other than `variationValue`. `FlagsNumericJSON` reads the value from the original text, so
        /// a number such as `1e400` fails only the typed read of the value, as in the browser and the network parser.
        private struct FlagFields: Decodable {
            let fields: [String: AnyValue]

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: DynamicCodingKey.self)
                var fields: [String: AnyValue] = [:]
                for key in container.allKeys where key.stringValue != "variationValue" {
                    fields[key.stringValue] = try container.decode(AnyValue.self, forKey: key)
                }
                self.fields = fields
            }
        }

        private static let evaluationErrorsPath = ["data", "attributes", "flagEvaluationErrors"]

        private static func decodeResponse(_ response: String) throws -> ParsedResponse {
            let data = FlagsNumericJSON.utf8(Data(response.utf8))
            let decoder = JSONDecoder()
            let payload = try decoder.decode(Payload.self, from: data)
            let attributes = payload.attributes
            // Read the members from the bytes, as `FlagAssignmentsResponse.addingKeySpellings(from:)` does: `[String: Flag]`
            // would merge canonically equivalent keys, which the browser and the network parser keep apart.
            let bytes = Array(data)
            guard let flagMembers = JSONObjectMembers.members(at: FlagAssignmentsResponse.flagAssignmentsPath, in: bytes),
                  let errorMembers = payload.hasEvaluationErrors ? JSONObjectMembers.members(at: evaluationErrorsPath, in: bytes) : [] else {
                throw Failure.invalidPrecomputed
            }
            let flags = firstOfEachKey(flagMembers), evaluationErrors = firstOfEachKey(errorMembers)
            guard Set(flags.map { Data($0.key.utf8) }).isDisjoint(with: evaluationErrors.map { Data($0.key.utf8) }),
                  let createdAt = attributes["createdAt"], validTimestamp(createdAt) else {
                throw Failure.invalidPrecomputed
            }

            // Reuse encoding and opt-out metadata validation without changing the network parser.
            var metadata = attributes
            metadata["flags"] = .dictionary([:])
            let metadataData = try JSONEncoder().encode(["data": AnyValue.dictionary(["attributes": .dictionary(metadata)])])
            let parsed = try decoder.decode(FlagAssignmentsResponse.self, from: metadataData)
            // Dependency evaluations are validated like the browser does, and kept for evaluation.
            var isDependencyKey: (String) -> Bool = { _ in true }
            if let obfuscation = parsed.obfuscation {
                // Validate even keys whose values failed to decode.
                try obfuscation.validateKeys(flags.map { $0.key } + evaluationErrors.map { $0.key }, codingPath: [])
                // An encoded response can list dependencies only if it declares how their keys are encrypted.
                let encryptsKeys = encryptsDependencyKeys(attributes["obfuscation"])
                isDependencyKey = { encryptsKeys && isEncryptedDependencyKey($0) }
            }

            // Decode flags independently; a malformed assignment must not hide its valid siblings.
            var assignments = FlagAssignmentsResponse(
                flags: [:],
                obfuscation: parsed.obfuscation,
                experimentationOptOut: parsed.experimentationOptOut,
                experimentationOptOutMode: parsed.experimentationOptOutMode,
                experimentationOptOutAt: parsed.experimentationOptOutAt,
                hasMalformedOptOutMetadata: parsed.hasMalformedOptOutMetadata,
                // Keeps evaluation telemetry consent, as the network parser does.
                observeFullEvaluationData: parsed.observeFullEvaluationData
            )
            var dependencyEvaluations: [Data: [DependencyEvaluation]] = [:]
            for (key, range) in flags {
                let flag = bytes[range]
                // An error result belongs in `flagEvaluationErrors`, not in `flags`.
                if let fields = try? decoder.decode(FlagFields.self, from: Data(flag)).fields, fields["reason"] != .string("ERROR"),
                   let dependencies = parseDependencies(fields["dependencyEvaluations"], isKey: isDependencyKey),
                   case .string(let type) = fields["variationType"], let nativeType = nativeVariationType(type),
                   var assignment = decodeAssignment(type == nativeType ? Data(flag) : json(flag, variationType: nativeType)) {
                    assignment.observeFullEvaluationData = parsed.observeFullEvaluationData
                    assignments.place(assignment, for: key)
                    dependencyEvaluations[Data(key.utf8)] = dependencies.isEmpty ? nil : dependencies
                } else {
                    assignments.fail(key, invalidFlagMessage)
                }
            }
            // A valid error record is kept with its error code, so that reads return the server's error.
            var validErrors: [Data: EvaluationError] = [:]
            var invalidErrorKeys: Set<Data> = []
            for (key, range) in evaluationErrors {
                if let record = try? decoder.decode(AnyValue.self, from: Data(bytes[range])),
                   case let (error, dependencies)? = parseEvaluationError(record, isDependencyKey: isDependencyKey) {
                    validErrors[Data(key.utf8)] = error
                    dependencyEvaluations[Data(key.utf8)] = dependencies.isEmpty ? nil : dependencies
                } else {
                    assignments.fail(key, invalidEvaluationErrorMessage)
                    invalidErrorKeys.insert(Data(key.utf8))
                }
            }
            return ParsedResponse(
                assignments: assignments,
                evaluationErrors: validErrors,
                invalidEvaluationErrorKeys: invalidErrorKeys,
                dependencyEvaluations: dependencyEvaluations
            )
        }

        /// Keeps the first member of each key, compared by its bytes, as `JSONDecoder` keeps the first of two equal keys.
        private static func firstOfEachKey(_ members: [JSONObjectMembers.Member]) -> [JSONObjectMembers.Member] {
            var keys: Set<Data> = []
            return members.filter { keys.insert(Data($0.key.utf8)).inserted }
        }

        /// Decodes a flag with the numeric tokens of its original text, as the network parser does.
        private static func decodeAssignment(_ json: Data) -> FlagAssignment? {
            guard let assignment = try? FlagsNumericJSON.decode(FlagAssignment.self, from: json) else {
                return nil
            }
            if case .unknown = assignment.variation {
                return nil
            }
            return assignment
        }

        /// The flag's JSON with `variationType` set to the native type of a browser alias, such as `number` for `NUMERIC`.
        /// The other bytes stay as they are, so that `FlagsNumericJSON` reads the original text of the value.
        private static func json(_ flag: ArraySlice<UInt8>, variationType type: String) -> Data {
            var bytes = Array(flag)
            // Replace from the end, so that the ranges before each replacement stay valid.
            for member in (JSONObjectMembers.members(at: [], in: bytes) ?? []).reversed() where member.key == "variationType" {
                bytes.replaceSubrange(member.value, with: Array("\"\(type)\"".utf8))
            }
            return Data(bytes)
        }

        private static func validTimestamp(_ value: AnyValue) -> Bool {
            switch value {
            case .string, .int: return true
            case .double(let value): return value.isFinite
            default: return false
            }
        }

        /// Mirrors the browser's `isPrecomputedErrorFlag`, and returns the record with its dependency evaluations.
        private static func parseEvaluationError(
            _ value: AnyValue,
            isDependencyKey: (String) -> Bool
        ) -> (EvaluationError, [DependencyEvaluation])? {
            guard case .dictionary(let fields) = value, fields["reason"] == .string("ERROR"),
                  case .string(let errorCode) = fields["errorCode"], errorCode == "GENERAL",
                  fields["errorMessage"] == nil || nonEmptyString(fields["errorMessage"]) != nil,
                  let dependencies = parseDependencies(fields["dependencyEvaluations"], isKey: isDependencyKey) else {
                return nil
            }
            return (EvaluationError(errorCode: errorCode, errorMessage: nonEmptyString(fields["errorMessage"])), dependencies)
        }

        /// Mirrors the browser's `isDependencyEvaluations`: an optional list with one result per dependency key.
        /// Returns `nil` if the list is not valid.
        private static func parseDependencies(_ value: AnyValue?, isKey: (String) -> Bool) -> [DependencyEvaluation]? {
            guard case .array(let entries) = value ?? .array([]) else {
                return nil
            }
            // The UTF-8 bytes of each key: Swift `String` equality treats canonically equivalent keys as equal.
            var keys: Set<Data> = []
            var dependencies: [DependencyEvaluation] = []
            for entry in entries {
                guard case .dictionary(let fields) = entry, let key = nonEmptyString(fields["flagKey"]),
                      isKey(key), keys.insert(Data(key.utf8)).inserted, let dependency = parseDependency(key, fields) else {
                    return nil
                }
                dependencies.append(dependency)
            }
            return dependencies
        }

        /// Mirrors the browser's `isDependencyEvaluation`: an error result explains the failure, and any other
        /// result only says whether the dependency is in the assignment.
        private static func parseDependency(_ key: String, _ fields: [String: AnyValue]) -> DependencyEvaluation? {
            if fields["reason"] == .string("ERROR") {
                guard let errorCode = nonEmptyString(fields["errorCode"]), fields["isPresentInAssignment"] == nil,
                      fields["errorMessage"] == nil || nonEmptyString(fields["errorMessage"]) != nil else {
                    return nil
                }
                return .failed(flagKey: key, errorCode: errorCode, errorMessage: nonEmptyString(fields["errorMessage"]))
            }
            guard case .bool(let isPresentInAssignment) = fields["isPresentInAssignment"],
                  [fields["reason"], fields["errorCode"], fields["errorMessage"]].allSatisfy({ $0 == nil || $0 == .null }) else {
                return nil
            }
            return .evaluated(flagKey: key, isPresentInAssignment: isPresentInAssignment)
        }

        private static func nonEmptyString(_ value: AnyValue?) -> String? {
            guard case .string(let string) = value, !string.isEmpty else {
                return nil
            }
            return string
        }

        private static func encryptsDependencyKeys(_ obfuscation: AnyValue?) -> Bool {
            guard case .dictionary(let descriptor) = obfuscation,
                  case .dictionary(let encryption) = descriptor["dependencyKeyEncryption"] else {
                return false
            }
            return encryption["scheme"] == .string("dependency-key-hkdf-sha256-aes-256-gcm-v1")
        }

        /// Mirrors the browser's `isEncryptedDependencyKey`: unpadded base64url text. Keys are not decrypted.
        private static func isEncryptedDependencyKey(_ key: String) -> Bool {
            let length = key.utf8.count
            return length >= 38 && length % 4 != 1
                && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }

        /// The native type of a browser variation type, or `nil` for a type that neither reader knows. Native numeric
        /// types are kept, so that typed reads match the network parser.
        private static func nativeVariationType(_ type: String) -> String? {
            switch type {
            case "boolean", "string", "number", "integer", "float", "object": return type
            case "BOOLEAN": return "boolean"
            case "STRING": return "string"
            case "NUMBER", "NUMERIC", "INTEGER": return "number"
            case "OBJECT", "JSON": return "object"
            default: return nil
            }
        }
    }

    let precomputed: Precomputed?
    let failure: Failure?

    /// Reads only the precomputed entry; rules entries are not decoded or retained. Unlike the browser, which reports
    /// an unusable configuration when it evaluates, a configuration with only a rules entry fails here with `unsupportedRules`.
    static func fromString(_ wire: String) -> PortableFlagsConfiguration {
        guard nestingDepth(wire) <= maxNestingDepth,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: Data(wire.utf8)) else {
            return .init(precomputed: nil, failure: .invalidEnvelope)
        }
        // A browser context can hold two keys that Swift compares as equal, such as `caf\u{00E9}` and `cafe\u{0301}`, in
        // any of its objects. `[String: AnyValue]` keeps one of them, and the context could then match another context.
        // A context without keys has no object that could hold both, so it is not scanned.
        if envelope.precomputed?.context?.isEmpty == false, hasEquivalentKeys(at: ["precomputed", "context"], in: wire) {
            return .init(precomputed: nil, failure: .invalidPrecomputed)
        }
        return .init(precomputed: envelope.precomputed, failure: envelope.failure)
    }

    /// True when the value at `path`, or an object at any depth inside it, has two keys with different bytes that Swift
    /// `String` equality treats as equal. `JSONSerialization` keeps both keys, as the browser does.
    private static func hasEquivalentKeys(at path: [String], in json: String) -> Bool {
        // `JSONDecoder` skips a member that `JSONSerialization` cannot read, such as a number out of range. Without the
        // scan, the context could keep only one of two keys, so text that the scan cannot read counts as a collision.
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else {
            return true
        }
        var value: Any? = object
        for key in path {
            value = (value as? NSDictionary)?[key]
        }
        return value.map { containsEquivalentKeys($0) } ?? false
    }

    private static func containsEquivalentKeys(_ value: Any) -> Bool {
        if let object = value as? NSDictionary {
            return Set(object.allKeys.compactMap { $0 as? String }).count < object.count
                || object.allValues.contains { containsEquivalentKeys($0) }
        }
        return (value as? NSArray)?.contains { containsEquivalentKeys($0) } ?? false
    }

    /// The deepest nesting that the reader accepts, in the envelope and in the response. The decoders recurse once per
    /// level, and deeper input can overflow a 512 KB thread stack.
    static let maxNestingDepth = 100

    /// True when `value` has more than `limit` levels of arrays and objects. It recurses at most `limit` levels deep.
    static func isNested(_ value: AnyValue, deeperThan limit: Int) -> Bool {
        switch value {
        case .array(let values): return limit == 0 || values.contains { isNested($0, deeperThan: limit - 1) }
        case .dictionary(let values): return limit == 0 || values.values.contains { isNested($0, deeperThan: limit - 1) }
        default: return false
        }
    }

    /// The deepest nesting of arrays and objects in `json`. Brackets inside strings do not count.
    static func nestingDepth(_ json: String) -> Int {
        // JSON text has no raw NUL. With one, `JSONDecoder` can read the text as UTF-16 or UTF-32, which this scan of
        // UTF-8 bytes does not see.
        guard !json.utf8.contains(0) else {
            return .max
        }
        var depth = 0, deepest = 0, inString = false, escaped = false
        for byte in json.utf8 {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "["), UInt8(ascii: "{"):
                depth += 1
                deepest = max(deepest, depth)
            case UInt8(ascii: "]"), UInt8(ascii: "}"): depth -= 1
            default: break
            }
        }
        return deepest
    }

    func toString() throws -> String {
        let envelope = Envelope(precomputed: precomputed, failure: nil)
        return String(decoding: try JSONEncoder().encode(envelope), as: UTF8.self)
    }

    private struct Envelope: Codable {
        let precomputed: Precomputed?
        let failure: Failure?

        private enum CodingKeys: String, CodingKey { case version, precomputed, rules }

        init(precomputed: Precomputed?, failure: Failure?) {
            self.precomputed = precomputed
            self.failure = failure
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let version = try container.decode(Int.self, forKey: .version)
            guard version == 1 || version == 2 else { throw Failure.invalidEnvelope }
            if container.contains(.precomputed) {
                precomputed = try? container.decode(Precomputed.self, forKey: .precomputed)
                failure = precomputed == nil ? .invalidPrecomputed : nil
            } else {
                precomputed = nil
                // The browser reports "no usable capability" at evaluation. Fail here when the only entry is one this reader cannot decode.
                failure = container.contains(.rules) ? .unsupportedRules : nil
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(precomputed?.assignments.obfuscation == nil ? 1 : 2, forKey: .version)
            try container.encodeIfPresent(precomputed, forKey: .precomputed)
        }
    }
}

extension FlagsEvaluationContext {
    /// The context in the shape that a portable configuration saves: the attributes, and `targetingKey`, which replaces
    /// an attribute with the same name. Like the browser, it leaves out the `dd_assignment_token` credential.
    var portableContext: [String: AnyValue] {
        var context = attributes.merging(["targetingKey": .string(targetingKey)]) { _, targetingKey in targetingKey }
        context.removeValue(forKey: AssignmentAuthorization.contextAttribute)
        return context
    }
}
