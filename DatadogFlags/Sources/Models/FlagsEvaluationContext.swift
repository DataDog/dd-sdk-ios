/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Context information used for feature flag targeting and evaluation.
///
/// The evaluation context contains user or session information that determines which flag
/// variations are returned. This typically includes a unique identifier (targeting key) and
/// optional custom attributes for more granular targeting.
///
/// You can create an evaluation context and set it on the client before evaluating flags:
///
/// ```swift
/// let context = FlagsEvaluationContext(
///     targetingKey: "user-123",
///     attributes: [
///         "email": .string("user@example.com"),
///         "plan": .string("premium"),
///         "age": .int(25),
///         "beta_tester": .bool(true)
///     ]
/// )
///
/// client.setEvaluationContext(context)
/// ```
public struct FlagsEvaluationContext: Equatable, Codable {
    /// An empty evaluation context used for evaluation logging when no context has been set (PROVIDER_NOT_READY).
    static let empty: FlagsEvaluationContext = {
        var context = FlagsEvaluationContext(targetingKey: "", attributes: [:])
        context.hasTargetingKey = false
        return context
    }()

    internal var hasTargetingKey = true

    private enum CodingKeys: String, CodingKey {
        case targetingKey, attributes
    }

    /// The unique identifier used for targeting this user or session.
    ///
    /// This is typically a user ID, session ID, or device ID. The targeting key is used
    /// by the feature flag service to determine which variation to serve.
    public let targetingKey: String

    /// Custom attributes for more granular targeting.
    ///
    /// Attributes can include user properties, session data, or any other contextual information
    /// needed for flag evaluation rules. Use ``AnyValue`` to represent different data types.
    /// For environments that require subject authorization, the reserved `dd_assignment_token`
    /// string carries an opaque JWT for the assignment download. The SDK removes this field from
    /// targeting, persistence, and Datadog telemetry and sends it only in `DD-Assignment-Token`.
    ///
    /// ```swift
    /// let context = FlagsEvaluationContext(
    ///     targetingKey: "user-123",
    ///     attributes: [
    ///         "email": .string("user@example.com"),
    ///         "plan": .string("premium"),
    ///         "signup_date": .string("2024-01-15")
    ///     ]
    /// )
    /// ```
    public let attributes: [String: AnyValue]

    /// Creates a new evaluation context.
    ///
    /// - Parameters:
    ///   - targetingKey: The unique identifier for targeting. Typically a user ID or session ID.
    ///   - attributes: Custom attributes for targeting rules. Defaults to an empty dictionary.
    public init(targetingKey: String, attributes: [String: AnyValue] = [:]) {
        self.targetingKey = targetingKey
        self.attributes = attributes
    }
}

extension FlagsEvaluationContext {
    /// Compares the encoded bytes. `==` compares strings by canonical equivalence, so a precomposed and a
    /// decomposed targeting key are equal, but the requests carry different bytes. A signed proof binds the bytes.
    /// It compares the UTF-8 bytes of every string and key in place. Only a mixed int and double pair is encoded.
    internal func hasSameWireIdentity(as other: FlagsEvaluationContext) -> Bool {
        targetingKey.utf8.elementsEqual(other.targetingKey.utf8)
            && AnyValue.dictionary(attributes).hasSameWireIdentity(as: .dictionary(other.attributes))
    }
}

extension AnyValue {
    fileprivate func hasSameWireIdentity(as other: AnyValue) -> Bool {
        switch (self, other) {
        case let (.string(lhs), .string(rhs)):
            return lhs.utf8.elementsEqual(rhs.utf8)
        case let (.array(lhs), .array(rhs)):
            return lhs.elementsEqual(rhs) { $0.hasSameWireIdentity(as: $1) }
        case let (.dictionary(lhs), .dictionary(rhs)):
            // Keys that differ only in normalization are the same dictionary key, so compare their bytes too.
            return lhs.count == rhs.count && lhs.allSatisfy { key, value in
                guard let index = rhs.index(forKey: key) else {
                    return false
                }
                return rhs[index].key.utf8.elementsEqual(key.utf8) && value.hasSameWireIdentity(as: rhs[index].value)
            }
        case let (.double(lhs), .double(rhs)):
            // `0.0 == -0.0`, but they encode as `0` and `-0`. Distinct bit patterns encode differently.
            return lhs.bitPattern == rhs.bitPattern
        case (.int, .double), (.double, .int):
            // `.int(1)` and `.double(1)` both encode as `1`, but `.int(10_000_000_000_000_000)` and `.double(1e16)` do not.
            // So compare the bytes of the request encoder. This mixed case is rare.
            let encoder = JSONEncoder.dd.default()
            guard let lhs = try? encoder.encode([self]), let rhs = try? encoder.encode([other]) else {
                return false
            }
            return lhs == rhs
        default:
            return self == other
        }
    }
}

extension FlagsEvaluationContext {
    /// Removes the reserved assignment credential before the context enters targeting, storage, or telemetry.
    internal func extractingAssignmentAuthorization() -> AssignmentAuthorization {
        var targetingAttributes = attributes
        let suppliedValue = targetingAttributes.removeValue(forKey: AssignmentAuthorization.contextAttribute)
        let targetingContext = FlagsEvaluationContext(targetingKey: targetingKey, attributes: targetingAttributes)

        switch suppliedValue {
        case nil, .null, .string(""):
            return AssignmentAuthorization(context: targetingContext, token: nil, shouldWarn: false)
        case .string(let value) where AssignmentAuthorization.usableToken(value) != nil:
            // JWT contents are intentionally opaque. The assignment endpoint validates all claims,
            // including expiration, without relying on the customer's device clock.
            return AssignmentAuthorization(context: targetingContext, token: value, shouldWarn: false)
        default:
            return AssignmentAuthorization(context: targetingContext, token: nil, shouldWarn: true)
        }
    }

    /// Parse the customer-owned timestamp without coercing other context value types.
    internal func experimentationOptOut(mode: FlagsClient.ExperimentationOptOutMode) throws -> ExperimentationOptOut? {
        guard mode != .disabled else {
            return nil
        }
        guard let value = attributes[ExperimentationOptOut.contextAttribute] else {
            return nil
        }
        guard case .string(let timestamp) = value else { throw FlagsError.invalidContext }
        let cutoff = try OptOutInstant(rfc3339: timestamp)
        return mode == .immediate ? .immediate : .futureExperimentsOnly(cutoff: cutoff)
    }
}

internal struct AssignmentAuthorization {
    static let contextAttribute = "dd_assignment_token"
    static let header = "DD-Assignment-Token"
    static let rejectionCode = "ASSIGNMENT_AUTHORIZATION_FAILED"
    static let unusableTokenWarning = "Assignment token omitted: expected a string containing only printable ASCII characters without whitespace. Continuing without an assignment token."

    let context: FlagsEvaluationContext
    let token: String?
    let shouldWarn: Bool

    /// Matches the browser's transport-safe input subset without interpreting the credential.
    static func usableToken(_ value: String?) -> String? {
        guard let value, !value.isEmpty,
              value.utf8.allSatisfy({ (0x21...0x7e).contains($0) }) else {
            return nil
        }
        return value
    }
}

internal enum ExperimentationOptOut: Equatable, Codable {
    static let contextAttribute = "dd_experimentation_opt_out_at"

    case immediate
    case futureExperimentsOnly(cutoff: OptOutInstant)

    var wireMode: String {
        switch self {
        case .immediate: return "immediate"
        case .futureExperimentsOnly: return "future_experiments_only"
        }
    }

    static func accepts(_ response: FlagAssignmentsResponse, for policy: ExperimentationOptOut?) -> Bool {
        guard let policy else {
            // An unfiltered request must not install assignments filtered for another policy.
            return !response.hasMalformedOptOutMetadata
                && response.experimentationOptOut != true
                && response.experimentationOptOutMode == nil
                && response.experimentationOptOutAt == nil
        }
        return policy.isAcknowledged(by: response)
    }

    func isAcknowledged(by response: FlagAssignmentsResponse) -> Bool {
        switch self {
        case .immediate:
            return response.experimentationOptOut == true
                && (response.experimentationOptOutMode == wireMode
                    || (response.experimentationOptOutMode == nil && response.experimentationOptOutAt == nil))
        case .futureExperimentsOnly(let cutoff):
            guard response.experimentationOptOutMode == wireMode,
                  let acknowledged = response.experimentationOptOutAt,
                  let instant = try? OptOutInstant(rfc3339: acknowledged) else { return false }
            return instant == cutoff
        }
    }
}

/// An RFC3339 instant with nanosecond precision.
internal struct OptOutInstant: Hashable, Codable {
    /// Whole seconds since 1970-01-01T00:00:00Z.
    let seconds: Int64
    /// Nanoseconds within the second, truncated to 9 digits.
    let nanoseconds: Int32

    init(rfc3339 timestamp: String) throws {
        let input = timestamp.uppercased()
        guard let match = Self.pattern?.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else {
            throw FlagsError.invalidContext
        }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: input).map { String(input[$0]) }
        }
        let dateTime = group(1)
        let fraction = group(2)
        let offsetSign = group(3)
        let offsetHours = group(4).flatMap { Int64($0) }
        let offsetMinutes = group(5).flatMap { Int64($0) }

        // `DateFormatter` validates the calendar fields; the round trip rejects rolled-over dates such as April 31.
        guard let dateTime, let date = Self.formatter.date(from: dateTime), Self.formatter.string(from: date) == dateTime else {
            throw FlagsError.invalidContext
        }

        var offset: Int64 = 0
        if let offsetSign, let offsetHours, let offsetMinutes {
            guard offsetHours < 24, offsetMinutes < 60 else { throw FlagsError.invalidContext }
            offset = (offsetHours * 3_600 + offsetMinutes * 60) * (offsetSign == "-" ? -1 : 1)
        }

        let seconds = Int64(date.timeIntervalSince1970) - offset
        let nanosecondDigits = (fraction ?? "").prefix(9).padding(toLength: 9, withPad: "0", startingAt: 0)
        guard Self.supportedRange.contains(seconds), let nanoseconds = Int32(nanosecondDigits) else {
            throw FlagsError.invalidContext
        }
        self.seconds = seconds
        self.nanoseconds = nanoseconds
    }

    // Groups: 1 date and time, 2 fraction digits, 3 offset sign, 4 offset hours, 5 offset minutes.
    private static let pattern = try? NSRegularExpression(
        pattern: #"^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.([0-9]+))?(?:Z|([+-])([0-9]{2}):([0-9]{2}))\z"#
    )

    /// Years 0000 to 9999 in UTC.
    private static let supportedRange: Range<Int64> = -62_167_219_200..<253_402_300_800

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        // Apply Gregorian rules across the supported range, including dates before 1582.
        formatter.gregorianStartDate = Date(timeIntervalSince1970: TimeInterval(supportedRange.lowerBound))
        // The extended year field includes year zero.
        formatter.dateFormat = "uuuu-MM-dd'T'HH:mm:ss"
        formatter.isLenient = false
        return formatter
    }()
}
