/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

extension URLRequest {
    internal static func flagAssignmentsRequest(
        url: URL,
        evaluationContext: FlagsEvaluationContext,
        context: DatadogContext,
        customHeaders: [String: String]?,
        flagSelection: CanonicalFlagSelection?,
        experimentationOptOut: ExperimentationOptOut? = nil,
        diagnostics: FlagsRequestDiagnostics.Snapshot? = nil,
        assignmentToken: String? = nil,
        attributeValues: FlagAssignmentsRequestBody.AttributeValues = .typed
    ) throws -> URLRequest {
        let authorization = evaluationContext.extractingAssignmentAuthorization()
        let evaluationContext = authorization.context
        let assignmentToken = AssignmentAuthorization.usableToken(assignmentToken ?? authorization.token)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Content-Type")
        request.setValue("gzip, deflate, br", forHTTPHeaderField: "Accept-Encoding")
        // Bridge SDKs that consume raw snapshots cannot resolve encoded keys yet.
        if FlagKeyObfuscation.isSupported(source: context.source) {
            request.setValue(
                [FlagKeyObfuscation.capability].sorted().joined(separator: ","),
                forHTTPHeaderField: "X-DD-FEATURE-FLAGS-CAPABILITIES"
            )
        }
        request.setConfigurationHeaders(context: context, customHeaders: customHeaders)
        request.setValue(assignmentToken, forHTTPHeaderField: AssignmentAuthorization.header)

        let requestBody = FlagAssignmentsRequestBody(
            environment: FlagAssignmentsRequestBody.Environment(
                name: context.env,
                datadogEnvironment: context.env
            ),
            source: FlagAssignmentsRequestBody.Source(context: context),
            subject: FlagAssignmentsRequestBody.Subject(
                targetingKey: evaluationContext.targetingKey,
                targetingAttributes: attributeValues.targetingAttributes(of: evaluationContext)
            ),
            flagSelection: flagSelection,
            experimentationOptOut: experimentationOptOut,
            diagnostics: diagnostics
        )

        let encoder = JSONEncoder.dd.default()
        request.httpBody = try encoder.encode(requestBody)

        return request
    }

    /// The `GET` of the rules endpoint, as the browser's `fetchRulesConfiguration` sends it: `Accept: application/protobuf`,
    /// the headers that the precomputed request also sends, and the SDK name and version, which the browser sends only to
    /// this endpoint. It has no body, so it sends no request diagnostics, as in the browser.
    internal static func rulesConfigurationRequest(
        url: URL,
        context: DatadogContext,
        customHeaders: [String: String]?
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/protobuf", forHTTPHeaderField: "Accept")
        // The values of the precomputed body's `source`, as the browser writes its `sourcePayload` in both places.
        let source = FlagAssignmentsRequestBody.Source(context: context)
        request.setValue(source.sdkName, forHTTPHeaderField: "DD-Client-Library-Language")
        request.setValue(source.sdkVersion, forHTTPHeaderField: "DD-Client-Library-Version")
        request.setConfigurationHeaders(context: context, customHeaders: customHeaders)
        return request
    }

    /// The headers of both configuration requests. The custom headers come last, so they replace an SDK header of the same name.
    private mutating func setConfigurationHeaders(context: DatadogContext, customHeaders: [String: String]?) {
        setValue(context.clientToken, forHTTPHeaderField: "dd-client-token")

        if let applicationId = context.additionalContext(ofType: RUMCoreContext.self)?.applicationID {
            setValue(applicationId, forHTTPHeaderField: "dd-application-id")
        }

        // Same value RUM puts on its events: the configured service, or core's default
        // (the bundle identifier, or "ios" without one).
        if !context.service.isEmpty {
            setValue(context.service, forHTTPHeaderField: "dd-service")
        }

        if let customHeaders {
            for (key, value) in customHeaders {
                // The evaluation context is the sole source of the reserved credential.
                if key.caseInsensitiveCompare(AssignmentAuthorization.header) != .orderedSame {
                    setValue(value, forHTTPHeaderField: key)
                }
            }
        }
    }
}

internal struct FlagAssignmentsRequestBody {
    /// How the request writes the context in `targeting_attributes`.
    enum AttributeValues {
        /// The attributes as typed JSON values, as `FlagsClient` sends them.
        case typed
        /// Every value of the whole context, `targetingKey` included, as a string, as the browser's
        /// `fetchPrecomputedConfiguration` sends it: `typeof value === 'string' ? value : JSON.stringify(value)`.
        case strings

        func targetingAttributes(of context: FlagsEvaluationContext) -> [String: AnyValue] {
            switch self {
            case .typed:
                return context.attributes
            case .strings:
                return context.portableContext.mapValues { .string($0.browserRequestText) }
            }
        }
    }

    struct Subject: Encodable {
        private enum CodingKeys: String, CodingKey {
            case targetingKey = "targeting_key"
            case targetingAttributes = "targeting_attributes"
        }

        let targetingKey: String
        let targetingAttributes: [String: AnyValue]
    }

    struct Environment: Encodable {
        private enum CodingKeys: String, CodingKey {
            case name
            case datadogEnvironment = "dd_env"
        }

        let name: String
        let datadogEnvironment: String
    }

    struct Source: Encodable {
        private enum CodingKeys: String, CodingKey {
            case sdkName = "sdk_name"
            case sdkVersion = "sdk_version"
        }

        let sdkName: String
        let sdkVersion: String

        /// The SDK that sends the request: `dd-sdk-ios`, or the source of a bridge SDK, and its version.
        init(context: DatadogContext) {
            self.sdkName = context.source == "ios" ? "dd-sdk-ios" : context.source
            self.sdkVersion = context.sdkVersion
        }
    }

    let environment: Environment
    let source: Source
    let subject: Subject
    let flagSelection: CanonicalFlagSelection?
    var experimentationOptOut: ExperimentationOptOut?
    var diagnostics: FlagsRequestDiagnostics.Snapshot? = nil
}

extension FlagAssignmentsRequestBody: Encodable {
    private enum CodingKeys: String, CodingKey {
        case diagnostics
        case type
        case data
        case attributes
        case flags
        case environment = "env"
        case source
        case subject
        case flagSelection = "flag_selection"
        case evaluationOptions = "evaluation_options"
        case experimentationOptOutMode = "experimentation_opt_out_mode"
    }

    func encode(to encoder: any Encoder) throws {
        var rootContainer = encoder.container(keyedBy: CodingKeys.self)

        try rootContainer.encodeIfPresent(diagnostics, forKey: .diagnostics)
        var dataContainer = rootContainer.nestedContainer(keyedBy: CodingKeys.self, forKey: .data)
        try dataContainer.encode("precompute-assignments-request", forKey: .type)

        var attributesContainer = dataContainer.nestedContainer(keyedBy: CodingKeys.self, forKey: .attributes)
        try attributesContainer.encode(environment, forKey: .environment)
        try attributesContainer.encode(source, forKey: .source)
        try attributesContainer.encode(subject, forKey: .subject)
        if let experimentationOptOut {
            var options = attributesContainer.nestedContainer(keyedBy: CodingKeys.self, forKey: .evaluationOptions)
            try options.encode(experimentationOptOut.wireMode, forKey: .experimentationOptOutMode)
        }
        try attributesContainer.encodeIfPresent(flagSelection, forKey: .flagSelection)
    }
}

internal enum FlagSelectionDropReason: String, Error {
    case tooManyValues = "too_many_values"
    case invalidKeyPattern = "invalid_key_pattern"
    case invalidTag = "invalid_tag"

    var limit: String {
        switch self {
        case .tooManyValues: return "each list accepts at most \(CanonicalFlagSelection.maxValues) values"
        case .invalidKeyPattern: return "each key pattern is at most \(CanonicalFlagSelection.maxKeyPatternBytes) UTF-8 bytes"
        case .invalidTag: return "each tag is at most \(CanonicalFlagSelection.maxTagBytes) UTF-8 bytes"
        }
    }
}

/// A flag selection canonicalized and validated the same way the server does.
internal struct CanonicalFlagSelection: Codable {
    private enum CodingKeys: String, CodingKey {
        case tags
        case keyPatterns = "key_patterns"
    }

    static let maxValues = 31
    static let maxTagBytes = 200
    static let maxKeyPatternBytes = 200

    // The Unicode White_Space property, which the server trims with Rust's `str::trim`.
    // Listed explicitly so trimming does not depend on the OS Unicode data.
    private static let whiteSpace: Set<Unicode.Scalar> = [
        "\u{0009}", "\u{000A}", "\u{000B}", "\u{000C}", "\u{000D}", "\u{0020}", "\u{0085}", "\u{00A0}", "\u{1680}",
        "\u{2000}", "\u{2001}", "\u{2002}", "\u{2003}", "\u{2004}", "\u{2005}", "\u{2006}", "\u{2007}", "\u{2008}",
        "\u{2009}", "\u{200A}", "\u{2028}", "\u{2029}", "\u{202F}", "\u{205F}", "\u{3000}",
    ]

    let tags: [String]
    let keyPatterns: [String]

    /// Returns `nil` when there is no selection or both lists are empty after canonicalization.
    static func make(from selection: Flags.FlagSelection?) -> Result<CanonicalFlagSelection?, FlagSelectionDropReason> {
        guard let selection else {
            return .success(nil)
        }
        let tags = canonicalize(selection.tags)
        let keyPatterns = canonicalize(selection.keyPatterns)

        if tags.count > maxValues || keyPatterns.count > maxValues {
            return .failure(.tooManyValues)
        }
        if keyPatterns.contains(where: { $0.utf8.count > maxKeyPatternBytes }) {
            return .failure(.invalidKeyPattern)
        }
        if tags.contains(where: { $0.utf8.count > maxTagBytes }) {
            return .failure(.invalidTag)
        }
        if tags.isEmpty && keyPatterns.isEmpty {
            return .success(nil)
        }
        return .success(CanonicalFlagSelection(tags: tags, keyPatterns: keyPatterns))
    }

    /// How the logs name the selection of `FlagsClient`.
    static let configurationOption = "`Flags.Configuration.flagSelection`"
    /// How the logs name the selection that a standalone fetch takes with each call, as the browser's `flagSelection` option.
    static let fetchOption = "`flagSelection`"

    /// Canonicalizes the selection, or logs and reports why it is dropped and returns `nil`.
    static func resolve(
        _ selection: Flags.FlagSelection?,
        telemetry: Telemetry,
        option: String = configurationOption
    ) -> CanonicalFlagSelection? {
        switch make(from: selection) {
        case .success(let canonical):
            return canonical
        case .failure(let reason):
            reportDropped(reason, limit: reason.limit, option: option, telemetry: telemetry)
            return nil
        }
    }

    /// Logs and reports a selection that is not sent, as the browser's `reportDroppedFlagSelection` does.
    static func reportDropped(_ reason: FlagSelectionDropReason, limit: String, option: String, telemetry: Telemetry) {
        DD.logger.error("\(option) was not sent (\(reason.rawValue): \(limit)). Loading the full flag configuration.")
        telemetry.debug("Flag selection dropped", attributes: ["reason": reason.rawValue])
    }

    /// The longest URL of a rules request with a selection. The CDN answers a URL over 8 KB with 414 URI Too Long.
    static let maxRulesURLBytes = 8_192

    /// The rules URL with the selection as query parameters, as the browser's `appendFlagSelectionToUrl` writes them:
    /// one `selected_flag_tags` per tag, then one `selected_flag_key_patterns` per key pattern, in canonical order.
    /// Returns `nil` when the URL would be longer than `maxRulesURLBytes`.
    func appended(toRulesURL url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let parameters = tags.map { "selected_flag_tags=" + Self.encodeQueryValue($0) }
            + keyPatterns.map { "selected_flag_key_patterns=" + Self.encodeQueryValue($0) }
        components.percentEncodedQuery = ([components.percentEncodedQuery ?? ""] + parameters)
            .filter { !$0.isEmpty }
            .joined(separator: "&")
        // Every character is ASCII after percent-encoding, so the length of the string is its length in bytes.
        guard let selected = components.url, selected.absoluteString.utf8.count <= Self.maxRulesURLBytes else {
            return nil
        }
        return selected
    }

    /// The browser's `encodeQueryValue`: `encodeURIComponent`, which also encodes `!'()*`. So every UTF-8 byte is
    /// percent-encoded, except the unreserved characters of RFC 3986: letters, digits, `-`, `.`, `_` and `~`.
    private static func encodeQueryValue(_ value: String) -> String {
        percentEncoded(value, spaceAsPlus: false) { $0.isASCIILetterOrDigit || "-._~".utf8.contains($0) }
    }

    private static func canonicalize(_ values: [String]) -> [String] {
        // Dedupe on bytes: Swift `String` equality treats NFC and NFD forms as equal, and the server does not.
        var seen: Set<Data> = []
        var unique: [String] = []
        for value in values {
            let trimmed = trimmingWhiteSpace(value)
            if !trimmed.isEmpty && seen.insert(Data(trimmed.utf8)).inserted {
                unique.append(trimmed)
            }
        }
        return unique.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    private static func trimmingWhiteSpace(_ value: String) -> String {
        let scalars = value.unicodeScalars
        guard let first = scalars.firstIndex(where: { !whiteSpace.contains($0) }),
              let last = scalars.lastIndex(where: { !whiteSpace.contains($0) }) else {
            return ""
        }
        return String(scalars[first...last])
    }
}

extension URL {
    /// The URL with its `dd_env` query parameter set to `environment`, as the browser's `url.searchParams.set('dd_env', …)`
    /// does: the first `dd_env` parameter takes the value and the others are removed, or the parameter is added at the end.
    /// As in the browser, a parameter is `dd_env` when its decoded name is `dd_env`, so `%64d_env` is `dd_env` too.
    /// The value is written as `URLSearchParams` writes it: a space is `+`, and every byte but letters, digits and `*-._`
    /// is percent-encoded. The other parameters keep their encoding, where the browser writes them again in its own.
    func settingDatadogEnvironment(_ environment: String) -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else {
            return self
        }
        let parameter = "dd_env=" + percentEncoded(environment, spaceAsPlus: true) {
            $0.isASCIILetterOrDigit || "*-._".utf8.contains($0)
        }
        var parameters: [String] = []
        var isSet = false
        for existing in (components.percentEncodedQuery ?? "").split(separator: "&") {
            guard formDecodedName(of: existing) == "dd_env" else {
                parameters.append(String(existing))
                continue
            }
            if !isSet {
                parameters.append(parameter)
                isSet = true
            }
        }
        if !isSet {
            parameters.append(parameter)
        }
        components.percentEncodedQuery = parameters.joined(separator: "&")
        return components.url ?? self
    }
}

/// The name of a query parameter, decoded as `URLSearchParams` decodes it: a `+` is a space, then percent-decoding.
/// Returns `nil` when the name has an invalid percent-encoding, or is not UTF-8. Such a name is never `dd_env`.
private func formDecodedName(of parameter: Substring) -> String? {
    let name = parameter.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
    return name.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
}

/// Percent-encodes the UTF-8 bytes of `value` that `keeps` rejects, with uppercase hexadecimal digits.
private func percentEncoded(_ value: String, spaceAsPlus: Bool, keeps: (UInt8) -> Bool) -> String {
    let hexDigits = Array("0123456789ABCDEF".utf8)
    var encoded: [UInt8] = []
    encoded.reserveCapacity(value.utf8.count)
    for byte in value.utf8 {
        if keeps(byte) {
            encoded.append(byte)
        } else if spaceAsPlus && byte == UInt8(ascii: " ") {
            encoded.append(UInt8(ascii: "+"))
        } else {
            encoded += [UInt8(ascii: "%"), hexDigits[Int(byte >> 4)], hexDigits[Int(byte & 0x0F)]]
        }
    }
    return String(decoding: encoded, as: UTF8.self)
}

private extension UInt8 {
    var isASCIILetterOrDigit: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self)
            || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self)
    }
}

extension CanonicalFlagSelection: Equatable {
    // Compares bytes: Swift `String` equality treats NFC and NFD forms as equal, and the server does not.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tags.elementsEqual(rhs.tags) { $0.utf8.elementsEqual($1.utf8) }
            && lhs.keyPatterns.elementsEqual(rhs.keyPatterns) { $0.utf8.elementsEqual($1.utf8) }
    }
}

extension AnyValue {
    /// The text that the browser sends for a context value: `typeof value === 'string' ? value : JSON.stringify(value)`.
    var browserRequestText: String {
        if case .string(let string) = self {
            return string
        }
        return javaScriptJSON
    }

    /// The text that `JSON.stringify` writes for this value. A dictionary has no order, so its keys are sorted by their
    /// UTF-8 bytes, where the browser keeps the object's own order.
    private var javaScriptJSON: String {
        switch self {
        case .string(let string):
            return Self.javaScriptQuoted(string)
        case .bool(let bool):
            return bool ? "true" : "false"
        case .int(let int):
            // A JavaScript number is a Double, and the server stores every numeric attribute as a Double too. So an
            // integer above 2^53 is written as its nearest Double: 9007199254740993 is "9007199254740992".
            return Self.javaScriptNumber(Double(int))
        case .double(let double):
            return Self.javaScriptNumber(double)
        case .dictionary(let dictionary):
            let members = dictionary
                .sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
                .map { Self.javaScriptQuoted($0.key) + ":" + $0.value.javaScriptJSON }
            return "{" + members.joined(separator: ",") + "}"
        case .array(let array):
            return "[" + array.map { $0.javaScriptJSON }.joined(separator: ",") + "]"
        case .null:
            return "null"
        }
    }

    /// ECMAScript's `Number::toString`, which `JSON.stringify` uses: the shortest digits that read back as the same Double,
    /// with an exponent only below 1e-6 or from 1e21. NaN and the infinities are `null`, and -0 is `0`.
    private static func javaScriptNumber(_ number: Double) -> String {
        guard number.isFinite else {
            return "null"
        }
        guard number != 0 else {
            return "0"
        }
        // Swift's `description` also has the shortest digits that read back as the same Double, but in another form,
        // for example "30.0", "1e-07" or "1.5e+16". Read the digits and the exponent from it.
        let description = number.magnitude.description
        let exponentIndex = description.firstIndex(of: "e")
        let mantissa = exponentIndex.map { description[..<$0] } ?? description[...]
        let exponent = exponentIndex.flatMap { Int(description[description.index(after: $0)...]) } ?? 0
        let parts = mantissa.split(separator: ".", omittingEmptySubsequences: false)
        let integerPart = parts.first.map(String.init) ?? ""
        var digits = Array(integerPart + (parts.count > 1 ? String(parts[1]) : ""))
        // The number is 0.<digits> times 10 to the power of `point`.
        var point = integerPart.count + exponent
        while digits.first == "0" {
            digits.removeFirst()
            point -= 1
        }
        while digits.last == "0" {
            digits.removeLast()
        }

        let written: String
        if digits.count <= point && point <= 21 {
            written = String(digits) + String(repeating: "0", count: point - digits.count)
        } else if 0 < point && point <= 21 {
            written = String(digits[..<point]) + "." + String(digits[point...])
        } else if -6 < point && point <= 0 {
            written = "0." + String(repeating: "0", count: -point) + String(digits)
        } else {
            let power = point - 1
            let significand = digits.count == 1 ? String(digits) : String(digits[0]) + "." + String(digits[1...])
            written = significand + "e" + (power < 0 ? "-" : "+") + String(power.magnitude)
        }
        return number < 0 ? "-" + written : written
    }

    /// `JSON.stringify` of a string: it escapes the quote, the backslash and the control characters, and nothing else.
    private static func javaScriptQuoted(_ string: String) -> String {
        var quoted = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            case "\u{8}": quoted += "\\b"
            case "\u{C}": quoted += "\\f"
            case "\n": quoted += "\\n"
            case "\r": quoted += "\\r"
            case "\t": quoted += "\\t"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                quoted += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default:
                quoted.unicodeScalars.append(scalar)
            }
        }
        return quoted + "\""
    }
}
