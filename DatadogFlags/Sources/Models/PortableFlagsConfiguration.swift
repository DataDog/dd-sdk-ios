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
        let assignments: FlagAssignmentsResponse
        /// The valid records of `flagEvaluationErrors`, by flag key (a salted hash in an encoded configuration).
        let evaluationErrors: [String: EvaluationError]
        /// The keys of the `flagEvaluationErrors` records that are not valid. These flags are also in `failedFlags`.
        /// Check this set, not the message, to tell an invalid error record from an invalid assignment.
        let invalidEvaluationErrorKeys: Set<String>
        /// The `dependencyEvaluations` of each flag and error record that has some, by flag key.
        let dependencyEvaluations: [String: [DependencyEvaluation]]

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
            let evaluationErrors: [String: EvaluationError]
            let invalidEvaluationErrorKeys: Set<String>
            let dependencyEvaluations: [String: [DependencyEvaluation]]
        }

        /// The parts of a response that the codec reads. Each flag and each error record decodes on its own, so a value that
        /// does not decode, such as a number that does not fit in a `Double`, fails only that flag or record. As in the
        /// browser, its siblings stay usable.
        private struct Payload: Decodable {
            /// A flag in `flags`.
            struct Flag: Decodable {
                /// The flag as JSON, or `nil` if it does not decode.
                let value: AnyValue?
                /// The flag decoded from the original text, as the network parser decodes it.
                let assignment: FlagAssignment?

                init(from decoder: Decoder) throws {
                    value = try? AnyValue(from: decoder)
                    assignment = try? FlagAssignment(from: decoder)
                }
            }

            /// A record in `flagEvaluationErrors`.
            struct Record: Decodable {
                /// The record as JSON, or `nil` if it does not decode.
                let value: AnyValue?

                init(from decoder: Decoder) throws {
                    value = try? AnyValue(from: decoder)
                }
            }

            /// The attributes other than `flags` and `flagEvaluationErrors`.
            let attributes: [String: AnyValue]
            let flags: [String: Flag]
            /// A flag that failed to evaluate on the server has an error record instead of an assignment.
            let evaluationErrors: [String: Record]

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
                flags = try container.decode([String: Flag].self, forKey: flagsKey)
                // A present `flagEvaluationErrors` must be an object, also when it is `null`.
                evaluationErrors = container.contains(errorsKey) ? try container.decode([String: Record].self, forKey: errorsKey) : [:]
            }
        }

        private static func decodeResponse(_ response: String) throws -> ParsedResponse {
            let decoder = JSONDecoder()
            let payload = try decoder.decode(Payload.self, from: Data(response.utf8))
            let attributes = payload.attributes, flags = payload.flags, evaluationErrors = payload.evaluationErrors
            // Swift `String` equality treats canonically equivalent keys as equal, so compare their UTF-8 bytes.
            guard Set(flags.keys.map { Data($0.utf8) }).isDisjoint(with: evaluationErrors.keys.map { Data($0.utf8) }),
                  let createdAt = attributes["createdAt"], validTimestamp(createdAt) else {
                throw Failure.invalidPrecomputed
            }

            // Reuse encoding and opt-out metadata validation without changing the network parser.
            let encoder = JSONEncoder()
            var metadata = attributes
            metadata["flags"] = .dictionary([:])
            let metadataData = try encoder.encode(["data": AnyValue.dictionary(["attributes": .dictionary(metadata)])])
            let parsed = try decoder.decode(FlagAssignmentsResponse.self, from: metadataData)
            // Dependency evaluations are validated like the browser does, and kept for evaluation.
            var isDependencyKey: (String) -> Bool = { _ in true }
            if let obfuscation = parsed.obfuscation {
                // Validate even keys whose values failed to decode.
                try obfuscation.validateKeys(Array(flags.keys) + evaluationErrors.keys, codingPath: [])
                // An encoded response can list dependencies only if it declares how their keys are encrypted.
                let encryptsKeys = encryptsDependencyKeys(attributes["obfuscation"])
                isDependencyKey = { encryptsKeys && isEncryptedDependencyKey($0) }
            }

            // Decode flags independently; a malformed assignment must not hide its valid siblings.
            var validFlags: [String: FlagAssignment] = [:]
            var failedFlags: [String: String] = [:]
            var dependencyEvaluations: [String: [DependencyEvaluation]] = [:]
            for (key, entry) in flags {
                // An error result belongs in `flagEvaluationErrors`, not in `flags`.
                if let flag = entry.value, case .dictionary(let fields) = flag, fields["reason"] != .string("ERROR"),
                   let dependencies = parseDependencies(fields["dependencyEvaluations"], isKey: isDependencyKey),
                   let normalized = normalize(flag),
                   // Native types decode from the original text, as in the network parser: re-encoding can change a number.
                   let assignment = normalized == flag
                       ? entry.assignment
                       : (try? encoder.encode(normalized)).flatMap({ try? decoder.decode(FlagAssignment.self, from: $0) }) {
                    validFlags[key] = assignment
                    dependencyEvaluations[key] = dependencies.isEmpty ? nil : dependencies
                } else {
                    failedFlags[key] = invalidFlagMessage
                }
            }
            // A valid error record is kept with its error code, so that reads return the server's error.
            var validErrors: [String: EvaluationError] = [:]
            var invalidErrorKeys: Set<String> = []
            for (key, entry) in evaluationErrors {
                if let record = entry.value, case let (error, dependencies)? = parseEvaluationError(record, isDependencyKey: isDependencyKey) {
                    validErrors[key] = error
                    dependencyEvaluations[key] = dependencies.isEmpty ? nil : dependencies
                } else {
                    failedFlags[key] = invalidEvaluationErrorMessage
                    invalidErrorKeys.insert(key)
                }
            }
            let assignments = FlagAssignmentsResponse(
                flags: validFlags,
                failedFlags: failedFlags,
                obfuscation: parsed.obfuscation,
                experimentationOptOut: parsed.experimentationOptOut,
                experimentationOptOutMode: parsed.experimentationOptOutMode,
                experimentationOptOutAt: parsed.experimentationOptOutAt,
                hasMalformedOptOutMetadata: parsed.hasMalformedOptOutMetadata,
                // Keeps evaluation telemetry consent, as the network parser does.
                observeFullEvaluationData: parsed.observeFullEvaluationData
            )
            return ParsedResponse(
                assignments: assignments,
                evaluationErrors: validErrors,
                invalidEvaluationErrorKeys: invalidErrorKeys,
                dependencyEvaluations: dependencyEvaluations
            )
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

        private static func normalize(_ value: AnyValue) -> AnyValue? {
            guard case .dictionary(var flag) = value, case .string(let type) = flag["variationType"] else {
                return nil
            }
            // Preserve native numeric types so typed reads match the network parser.
            switch type {
            case "boolean", "string", "number", "integer", "float", "object": break
            case "BOOLEAN": flag["variationType"] = .string("boolean")
            case "STRING": flag["variationType"] = .string("string")
            case "NUMBER", "NUMERIC", "INTEGER": flag["variationType"] = .string("number")
            case "OBJECT", "JSON": flag["variationType"] = .string("object")
            default: return nil
            }
            return .dictionary(flag)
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
        return .init(precomputed: envelope.precomputed, failure: envelope.failure)
    }

    /// The deepest nesting that the reader accepts, in the envelope and in the response. The decoders recurse once per
    /// level, and deeper input can overflow a 512 KB thread stack.
    static let maxNestingDepth = 100

    /// The deepest nesting of arrays and objects in `json`. Brackets inside strings do not count.
    static func nestingDepth(_ json: String) -> Int {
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
