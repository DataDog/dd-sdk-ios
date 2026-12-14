/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal protocol FlagAssignmentsFetching {
    func flagAssignments(
        for evaluationContext: FlagsEvaluationContext,
        experimentationOptOut: ExperimentationOptOut?,
        diagnostics: FlagsRequestDiagnostics.Snapshot?,
        assignmentToken: String?,
        completion: @escaping (Result<FlagAssignmentsResponse, FlagsError>) -> Void
    )
}

extension FlagAssignmentsFetching {
    func flagAssignments(
        for evaluationContext: FlagsEvaluationContext,
        completion: @escaping (Result<FlagAssignmentsResponse, FlagsError>) -> Void
    ) {
        flagAssignments(
            for: evaluationContext,
            experimentationOptOut: nil,
            diagnostics: nil,
            assignmentToken: nil,
            completion: completion
        )
    }
}

/// How a fetch reads the response body.
///
/// `FlagsClient` reads it with the network parser, which fails the whole response when a required flag field does not
/// decode, and drops a flag with an unknown variation type.
/// The standalone fetch reads it with the codec of the portable configuration, which fails only the flag that does not
/// decode.
internal struct FlagAssignmentsReader<Entry> {
    /// Reads the body. `etag` is the `ETag` response header, or `nil` when it is absent or empty.
    let read: (_ body: Data, _ etag: String?) throws -> Entry
    /// The assignments of an entry, which the response checks use.
    let assignments: (Entry) -> FlagAssignmentsResponse
    /// Whether the assignments acknowledge the requested opt-out policy.
    let acknowledgesOptOut: (FlagAssignmentsResponse, ExperimentationOptOut?) -> Bool
    /// Whether to log the flags that failed to decode. `FlagsClient` drops them, so it logs them.
    let logsFailedFlags: Bool
}

internal final class FlagAssignmentsFetcher: FlagAssignmentsFetching {
    let customEndpoint: URL?
    let customHeaders: [String: String]?
    let flagSelection: CanonicalFlagSelection?

    private let featureScope: any FeatureScope
    private let assignmentFetchQueue: DispatchQueue
    private let fetch: (URLRequest, @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) -> Void
    private let unknownDestinationWarnings = UnknownFeatureDestinationWarnings()

    private static let flagSelectionIgnoredHeader = "DD-Flag-Selection-Ignored"
    private static let etagHeader = "ETag"
    // The reasons the server sends in `DD-Flag-Selection-Ignored`. Any other value, for example one set by a proxy
    // behind `customFlagsEndpoint`, is reported as `unknown`, so header content never reaches logs or telemetry.
    private static let flagSelectionIgnoredReasons = [
        "malformed_selection", "too_many_values", "invalid_key_pattern", "invalid_tag", "tag_load_failed"
    ]
    private static let unknownFlagSelectionIgnoredReason = "unknown"
    private static let redactedFlagSelectionIgnoredReason = "redacted"
    // The longest known reason is 19 bytes, so a longer value is reported as `unknown` without a lookup.
    private static let maxFlagSelectionIgnoredReasonBytes = 32

    convenience init(
        customEndpoint: URL?,
        customHeaders: [String: String]?,
        flagSelection: CanonicalFlagSelection?,
        featureScope: any FeatureScope
    ) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil

        let urlSession = URLSession(configuration: configuration)

        self.init(
            customEndpoint: customEndpoint,
            customHeaders: customHeaders,
            flagSelection: flagSelection,
            featureScope: featureScope,
            fetch: urlSession.fetch
        )
    }

    init(
        customEndpoint: URL?,
        customHeaders: [String: String]?,
        flagSelection: CanonicalFlagSelection?,
        featureScope: any FeatureScope,
        assignmentFetchQueue: DispatchQueue = DispatchQueue(
            label: "com.datadoghq.ios-sdk-flags-assignment-fetch",
            qos: .utility,
            autoreleaseFrequency: .workItem
        ),
        fetch: @escaping (URLRequest, @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) -> Void
    ) {
        self.customEndpoint = customEndpoint
        self.customHeaders = customHeaders
        self.flagSelection = flagSelection
        self.featureScope = featureScope
        self.assignmentFetchQueue = assignmentFetchQueue
        self.fetch = fetch
    }

    func flagAssignments(
        for evaluationContext: FlagsEvaluationContext,
        experimentationOptOut: ExperimentationOptOut?,
        diagnostics: FlagsRequestDiagnostics.Snapshot? = nil,
        assignmentToken: String? = nil,
        completion: @escaping (Result<FlagAssignmentsResponse, FlagsError>) -> Void
    ) {
        fetchedFlagAssignments(
            for: evaluationContext,
            experimentationOptOut: experimentationOptOut,
            diagnostics: diagnostics,
            assignmentToken: assignmentToken,
            attributeValues: .typed,
            reader: Self.networkReader,
            completion: completion
        )
    }

    /// `FlagsClient`'s reader: the network parser, and `FlagsClient`'s opt-out check. The parser fails the whole
    /// response when a required flag field does not decode, and drops a flag with an unknown variation type.
    private static var networkReader: FlagAssignmentsReader<FlagAssignmentsResponse> {
        FlagAssignmentsReader(
            read: { body, _ in try FlagsNumericJSON.decode(FlagAssignmentsResponse.self, from: body).addingKeySpellings(from: body) },
            assignments: { $0 },
            acknowledgesOptOut: ExperimentationOptOut.accepts,
            logsFailedFlags: true
        )
    }

    /// Same request, HTTP checks and obfuscation check as `flagAssignments`. `reader` reads the body, checks the
    /// opt-out acknowledgement and sets whether failed flags are logged. `attributeValues` sets how the request writes
    /// the context.
    func fetchedFlagAssignments<Entry>(
        for evaluationContext: FlagsEvaluationContext,
        experimentationOptOut: ExperimentationOptOut?,
        diagnostics: FlagsRequestDiagnostics.Snapshot?,
        assignmentToken: String?,
        attributeValues: FlagAssignmentsRequestBody.AttributeValues,
        reader: FlagAssignmentsReader<Entry>,
        completion: @escaping (Result<Entry, FlagsError>) -> Void
    ) {
        let authorization = evaluationContext.extractingAssignmentAuthorization()
        let evaluationContext = authorization.context
        let suppliedToken = assignmentToken ?? authorization.token
        let assignmentToken = AssignmentAuthorization.usableToken(suppliedToken)
        if authorization.shouldWarn || (suppliedToken?.isEmpty == false && assignmentToken == nil) {
            DD.logger.warn(AssignmentAuthorization.unusableTokenWarning)
        }
        withContext(completion: completion) { fetcher, context, completion in
            fetcher.fetchAssignments(
                for: evaluationContext,
                experimentationOptOut: experimentationOptOut,
                diagnostics: diagnostics,
                assignmentToken: assignmentToken,
                attributeValues: attributeValues,
                reader: reader,
                context: context,
                completion: completion
            )
        }
    }

    /// Fetches the rules-based configuration, as the browser's `fetchRulesConfiguration` does, and reads an OK body with
    /// `read`. The request is the rules `GET` of `URLRequest.rulesConfigurationRequest`, to the URL that `rulesURL` builds,
    /// with `flagSelection` in the query. `self.flagSelection` is the selection of `FlagsClient`'s precomputed body, so this
    /// fetch takes its own with each call, as the browser's does. A selection that is not sent is reported with each call.
    func fetchedRulesConfiguration<Entry>(
        flagSelection: Flags.FlagSelection?,
        read: @escaping (_ body: Data, _ etag: String?) throws -> Entry,
        completion: @escaping (Result<Entry, FlagsError>) -> Void
    ) {
        let selection = CanonicalFlagSelection.resolve(
            flagSelection,
            telemetry: featureScope.telemetry,
            option: CanonicalFlagSelection.fetchOption
        )
        withContext(completion: completion) { fetcher, context, completion in
            fetcher.fetchRules(flagSelection: selection, read: read, context: context, completion: completion)
        }
    }

    /// Runs `send` on the fetch queue with the SDK context, or completes with `.clientNotInitialized` when the fetcher is
    /// released before the context arrives.
    private func withContext<Entry>(
        completion: @escaping (Result<Entry, FlagsError>) -> Void,
        send: @escaping (FlagAssignmentsFetcher, DatadogContext, @escaping (Result<Entry, FlagsError>) -> Void) -> Void
    ) {
        // Repository callbacks can invoke application code; keep them off shared SDK work queues.
        let completion: (Result<Entry, FlagsError>) -> Void = { result in
            DispatchQueue.global(qos: .utility).async {
                completion(result)
            }
        }
        featureScope.context { [weak self] context in
            guard let self else {
                completion(.failure(.clientNotInitialized))
                return
            }

            self.assignmentFetchQueue.async {
                send(self, context, completion)
            }
        }
    }

    private func fetchRules<Entry>(
        flagSelection: CanonicalFlagSelection?,
        read: @escaping (Data, String?) throws -> Entry,
        context: DatadogContext,
        completion: @escaping (Result<Entry, FlagsError>) -> Void
    ) {
        var url = rulesURL(with: context)
        var requestCarriedFlagSelection = false
        if let flagSelection {
            if let selectedURL = flagSelection.appended(toRulesURL: url) {
                url = selectedURL
                requestCarriedFlagSelection = true
            } else {
                CanonicalFlagSelection.reportDropped(
                    .tooManyValues,
                    limit: "the request URL is at most \(CanonicalFlagSelection.maxRulesURLBytes) bytes",
                    option: CanonicalFlagSelection.fetchOption,
                    telemetry: featureScope.telemetry
                )
            }
        }
        let request = URLRequest.rulesConfigurationRequest(
            url: url,
            context: context,
            // Custom headers can carry proxy credentials, so only the custom endpoint receives them.
            customHeaders: customEndpoint != nil ? customHeaders : nil
        )
        fetch(request) { [assignmentFetchQueue, featureScope] result in
            assignmentFetchQueue.async {
                Self.handleRulesResult(
                    result,
                    requestCarriedFlagSelection: requestCarriedFlagSelection,
                    featureScope: featureScope,
                    read: read,
                    completion: completion
                )
            }
        }
    }

    private func fetchAssignments<Entry>(
        for evaluationContext: FlagsEvaluationContext,
        experimentationOptOut: ExperimentationOptOut?,
        diagnostics: FlagsRequestDiagnostics.Snapshot?,
        assignmentToken: String?,
        attributeValues: FlagAssignmentsRequestBody.AttributeValues,
        reader: FlagAssignmentsReader<Entry>,
        context: DatadogContext,
        completion: @escaping (Result<Entry, FlagsError>) -> Void
    ) {
        do {
            let request = try URLRequest.flagAssignmentsRequest(
                url: url(with: context),
                evaluationContext: evaluationContext,
                context: context,
                // Custom headers can carry proxy credentials, so only the custom endpoint receives them.
                customHeaders: customEndpoint != nil ? customHeaders : nil,
                flagSelection: flagSelection,
                experimentationOptOut: experimentationOptOut,
                diagnostics: diagnostics,
                assignmentToken: assignmentToken,
                attributeValues: attributeValues
            )
            fetch(request) { [assignmentFetchQueue, featureScope, flagSelection, unknownDestinationWarnings] result in
                assignmentFetchQueue.async {
                    Self.handleFetchResult(
                        result,
                        experimentationOptOut: experimentationOptOut,
                        supportsObfuscation: FlagKeyObfuscation.isSupported(source: context.source),
                        requestCarriedFlagSelection: flagSelection != nil,
                        requestCarriedAssignmentToken: assignmentToken != nil,
                        featureScope: featureScope,
                        unknownDestinationWarnings: unknownDestinationWarnings,
                        reader: reader,
                        completion: completion
                    )
                }
            }
        } catch let error {
            DD.logger.error("Failed to encode flag assignments request body.", error: error)
            featureScope.telemetry.error("Failed to encode flag assignments request body.", error: error)
            completion(.failure(.invalidConfiguration))
        }
    }

    /// Returns the reason to report for a `DD-Flag-Selection-Ignored` value, or `nil` when the header is absent or empty.
    /// Values are compared on bytes, case-sensitively and without trimming.
    private static func reportedFlagSelectionIgnoredReason(_ value: String?, redact: Bool) -> String? {
        guard let value, !value.isEmpty else {
            return nil
        }
        guard !redact else {
            return redactedFlagSelectionIgnoredReason
        }
        guard value.utf8.count <= maxFlagSelectionIgnoredReasonBytes,
              let reason = flagSelectionIgnoredReasons.first(where: { $0.utf8.elementsEqual(value.utf8) }) else {
            return unknownFlagSelectionIgnoredReason
        }
        return reason
    }

    private static func handleFetchResult<Entry>(
        _ result: Result<(Data, HTTPURLResponse), Error>,
        experimentationOptOut: ExperimentationOptOut?,
        supportsObfuscation: Bool,
        requestCarriedFlagSelection: Bool,
        requestCarriedAssignmentToken: Bool,
        featureScope: any FeatureScope,
        unknownDestinationWarnings: UnknownFeatureDestinationWarnings,
        reader: FlagAssignmentsReader<Entry>,
        completion: @escaping (Result<Entry, FlagsError>) -> Void
    ) {
        switch result {
        case let .success((data, httpResponse)):
            let ignoredReason = requestCarriedFlagSelection
                ? reportedFlagSelectionIgnoredReason(
                    httpResponse.value(forHTTPHeaderField: flagSelectionIgnoredHeader),
                    redact: requestCarriedAssignmentToken
                )
                : nil
            if httpResponse.statusCode == 401, isAssignmentAuthorizationRejection(data) {
                DD.logger.warn("Assignment download failed: \(AssignmentAuthorization.rejectionCode)")
                completion(.failure(.assignmentAuthorizationFailed))
                return
            }
            guard 200..<300 ~= httpResponse.statusCode else {
                let error = URLError(.badServerResponse)
                if requestCarriedAssignmentToken {
                    DD.logger.warn("Failed to fetch flag assignments from the server.")
                } else {
                    DD.logger.warn("Failed to fetch flag assignments from the server.", error: error)
                }
                completion(.failure(.networkError(error)))
                return
            }
            do {
                let entry = try reader.read(data, etag(of: httpResponse))
                let response = reader.assignments(entry)
                guard response.obfuscation == nil || supportsObfuscation else {
                    throw FlagsError.invalidResponse
                }

                guard reader.acknowledgesOptOut(response, experimentationOptOut) else {
                    throw FlagsError.invalidResponse
                }

                // Report an ignored selection only once the full configuration is accepted.
                if let ignoredReason {
                    reportIgnoredFlagSelection(ignoredReason, option: CanonicalFlagSelection.configurationOption, telemetry: featureScope.telemetry)
                }

                // Log any flags that failed to decode to telemetry
                if reader.logsFailedFlags && !response.failedFlags.isEmpty {
                    for (flagKey, errorDescription) in response.failedFlags {
                        if requestCarriedAssignmentToken {
                            // Do not reflect server-controlled response details when a credential was sent.
                            let message = "Failed to decode a flag from flag assignments response"
                            DD.logger.warn("\(message). Flag will be dropped from configuration.")
                            featureScope.telemetry.debug(message)
                        } else {
                            let message = "Failed to decode flag '\(flagKey)' from flag assignments response"
                            let error = InternalError(description: errorDescription)
                            DD.logger.warn("\(message). Flag will be dropped from configuration.", error: error)
                            featureScope.telemetry.debug(
                                message,
                                attributes: ["flagKey": flagKey, "errorDescription": errorDescription]
                            )
                        }
                    }
                }

                if !requestCarriedAssignmentToken {
                    unknownDestinationWarnings.warn(about: response.flags)
                }

                completion(.success(entry))
            } catch {
                let message = "Failed to decode \(FlagAssignmentsResponse.self) from flag assignments response"
                if requestCarriedAssignmentToken {
                    DD.logger.error(message)
                    featureScope.telemetry.error(message)
                } else {
                    featureScope.telemetry.error(message, error: error)
                }
                completion(.failure(.invalidResponse))
            }
        case .failure(let error):
            // The repository handles fetch failures through its error or stale state.
            if requestCarriedAssignmentToken {
                DD.logger.warn("Failed to fetch flag assignments from the server.")
                completion(.failure(.networkError(sanitizedTransportError(error))))
            } else {
                DD.logger.warn("Failed to fetch flag assignments from the server.", error: error)
                completion(.failure(.networkError(error)))
            }
        }
    }

    /// Handles a rules response as the browser's `fetchRulesConfiguration` does: a status that is not OK fails with the
    /// browser's message, and an OK body is read with `read`, which fails when the body does not decode.
    private static func handleRulesResult<Entry>(
        _ result: Result<(Data, HTTPURLResponse), Error>,
        requestCarriedFlagSelection: Bool,
        featureScope: any FeatureScope,
        read: (Data, String?) throws -> Entry,
        completion: @escaping (Result<Entry, FlagsError>) -> Void
    ) {
        switch result {
        case let .success((data, httpResponse)):
            guard 200..<300 ~= httpResponse.statusCode else {
                let error = FlagsConfigurationRequestError(
                    statusCode: httpResponse.statusCode,
                    message: "Failed to fetch flag configuration: \(configurationErrorMessage(body: data, response: httpResponse))"
                )
                DD.logger.warn("Failed to fetch the rules-based configuration from the server.", error: error)
                completion(.failure(.networkError(error)))
                return
            }
            let entry: Entry
            do {
                entry = try read(data, etag(of: httpResponse))
            } catch {
                featureScope.telemetry.error("Failed to decode the rules-based configuration response", error: error)
                completion(.failure(.invalidResponse))
                return
            }
            // As for `FlagsClient`, report an ignored selection only once the configuration is accepted. No credential is
            // sent to this endpoint, so the reason is never redacted.
            if requestCarriedFlagSelection,
               let ignoredReason = reportedFlagSelectionIgnoredReason(
                httpResponse.value(forHTTPHeaderField: flagSelectionIgnoredHeader),
                redact: false
               ) {
                reportIgnoredFlagSelection(ignoredReason, option: CanonicalFlagSelection.fetchOption, telemetry: featureScope.telemetry)
            }
            completion(.success(entry))
        case .failure(let error):
            DD.logger.warn("Failed to fetch the rules-based configuration from the server.", error: error)
            completion(.failure(.networkError(error)))
        }
    }

    /// The browser's `getErrorMessage`: for a body of type `application/vnd.api+json` or `application/json`, the `detail`
    /// of its first JSON:API error, or "Unknown error" when it has no `errors`. For another type, the status text, or
    /// "Unknown error" when there is none.
    ///
    /// `HTTPURLResponse` has no status text, so the message is always "Unknown error" there. The browser has none either
    /// over HTTP/2, which the Datadog CDN serves. A JSON body that has no string `detail` is also an "Unknown error". There,
    /// the browser fails with the error of reading the body, or writes the JavaScript text of the value, such as "undefined".
    static func configurationErrorMessage(body: Data, response: HTTPURLResponse) -> String {
        let unknownError = "Unknown error"
        let contentType = response.value(forHTTPHeaderField: "Content-Type")
        guard contentType == "application/vnd.api+json" || contentType == "application/json",
              let document = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let errors = document["errors"] as? [Any],
              let detail = (errors.first as? [String: Any])?["detail"] as? String else {
            return unknownError
        }
        return detail
    }

    /// The `ETag` response header, or `nil` when it is absent or empty.
    private static func etag(of response: HTTPURLResponse) -> String? {
        response.value(forHTTPHeaderField: etagHeader).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Logs and reports a selection that the server ignored, as the browser's `reportIgnoredFlagSelection` does.
    private static func reportIgnoredFlagSelection(_ reason: String, option: String, telemetry: Telemetry) {
        DD.logger.error("\(option) was ignored by the server (\(reason)). Loaded the full flag configuration.")
        // One id per reason: telemetry drops a repeated id within a session, so a shared id would hide later reasons.
        telemetry.debug(
            id: "flags:selection-ignored:\(reason)",
            message: "Flag selection ignored",
            attributes: ["reason": reason]
        )
    }

    private static func isAssignmentAuthorizationRejection(_ data: Data) -> Bool {
        guard let document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let errors = document["errors"] as? [Any] else {
            return false
        }
        // An unrelated or malformed sibling must not hide a typed rejection.
        return errors.contains { error in
            (error as? [String: Any])?["code"] as? String == AssignmentAuthorization.rejectionCode
        }
    }

    private static func sanitizedTransportError(_ error: Error) -> Error {
        guard let urlError = error as? URLError else {
            return URLError(.unknown)
        }
        // Keep the platform classification, but discard request/response details in userInfo.
        return URLError(urlError.code)
    }

    private func url(with context: DatadogContext) -> URL {
        customEndpoint ?? context.site.flagsEndpoint().appendingPathComponent("precompute-assignments")
    }

    /// The rules URL, as the browser's `buildConfigurationUrl(options, 'rules')`: the custom endpoint as it is, as the
    /// browser uses its `flaggingProxy` for both endpoints, or the site's `ufc-client` host. Then `dd_env` is set.
    private func rulesURL(with context: DatadogContext) -> URL {
        let url = customEndpoint ?? context.site.flagsEndpoint(subdomain: "ufc-client")
            .appendingPathComponent("api/v2/feature-flagging/config/rules-based/client")
        return url.settingDatadogEnvironment(context.env)
    }
}

/// A configuration request that the server answered with a status that is not OK.
/// `message` is the browser's error message: "Failed to fetch flag configuration: ", then the server's error detail.
internal struct FlagsConfigurationRequestError: Error, Equatable, CustomStringConvertible, LocalizedError {
    let statusCode: Int
    let message: String

    var description: String { message }
    var errorDescription: String? { message }
}

extension DatadogSite {
    internal func flagsEndpoint(subdomain: String = "preview") -> URL {
        switch self {
        // swiftlint:disable force_unwrapping
        case .us1: return URL(string: "https://\(subdomain).ff-cdn.datadoghq.com")!
        case .us3: return URL(string: "https://\(subdomain).ff-cdn.us3.datadoghq.com")!
        case .us5: return URL(string: "https://\(subdomain).ff-cdn.us5.datadoghq.com")!
        case .eu1: return URL(string: "https://\(subdomain).ff-cdn.datadoghq.eu")!
        case .ap1: return URL(string: "https://\(subdomain).ff-cdn.ap1.datadoghq.com")!
        case .ap2: return URL(string: "https://\(subdomain).ff-cdn.ap2.datadoghq.com")!
        case .uk1: return URL(string: "https://\(subdomain).ff-cdn.uk1.datadoghq.com")!
        case .us1_fed, .us2_fed:
            DD.logger.warn(
                """
                Government sites (us1_fed, us2_fed) are not officially supported for feature flags. \
                Falling back to us1 endpoint.
                """
            )
            return URL(string: "https://\(subdomain).ff-cdn.datadoghq.com")!
        // swiftlint:enable force_unwrapping
        }
    }
}

extension URLSession {
    internal func fetch(
        _ request: URLRequest,
        completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void
    ) {
        let task = self.dataTask(with: request) { data, response, error in
            if let error {
                completion(.failure(error))
                return
            }

            guard let data, let httpResponse = response as? HTTPURLResponse else {
                completion(.failure(URLError(.badServerResponse)))
                return
            }

            completion(.success((data, httpResponse)))
        }
        task.resume()
    }
}

/// Warns once for each distinct unknown feature destination, for a bounded number of names.
internal final class UnknownFeatureDestinationWarnings {
    static let maxWarnedNames = 64

    @ReadWriteLock
    private var warnedNames: Set<String> = []

    func warn(about flags: [String: FlagAssignment]) {
        for assignment in flags.values {
            for feature in assignment.features {
                for name in feature.destinations where SplitFeature.Destination(rawValue: name) == nil {
                    warnOnce(about: name)
                }
            }
        }
    }

    private func warnOnce(about name: String) {
        var isNew = false
        _warnedNames.mutate { names in
            guard names.count < Self.maxWarnedNames else {
                return
            }
            isNew = names.insert(name).inserted
        }
        if isNew {
            DD.logger.warn("Ignoring unknown feature destination '\(name)' in flag assignments.")
        }
    }
}
