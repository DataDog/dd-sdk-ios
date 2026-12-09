/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import DatadogInternal

internal extension RUMMethod {
    init(httpMethod: String?) {
        if let someMethod = httpMethod,
           let someCase = RUMMethod(rawValue: someMethod.uppercased()) {
            self = someCase
        } else {
            self = .get
        }
    }
}

internal extension RUMResourceType {
    /// Determines the `RUMResourceType` based on a given `URLRequest`.
    /// Returns `nil` if the kind cannot be determined with only `URLRequest` and `HTTPURLRespones` is needed.
    ///
    /// - Parameters:
    ///   - request: the `URLRequest` for the resource.
    init?(request: URLRequest) {
        let nativeHTTPMethods: Set<String> = ["POST", "PUT", "DELETE"]

        if let requestMethod = request.httpMethod?.uppercased(),
            nativeHTTPMethods.contains(requestMethod) {
            self = .native
        } else {
            return nil
        }
    }

    /// Determines the `RUMResourceType` based on the MIME type of given `HTTPURLResponse`.
    /// Defaults to `.other`.
    ///
    /// - Parameters:
    ///   - response: the `HTTPURLResponse` of the resource.
    init(response: HTTPURLResponse) {
        if let mimeType = response.mimeType {
            let components = mimeType.split(separator: "/")
            let type = components.first?.lowercased()
            let subtype = components.last?.split(separator: ";").first?.lowercased()

            switch (type, subtype) {
            case ("image", _): self = .image
            case ("video", _), ("audio", _): self = .media
            case ("font", _): self = .font
            case ("text", "css"): self = .css
            case ("text", "javascript"): self = .js
            default: self = .native
            }
        } else {
            self = .native
        }
    }
}

internal typealias RUMErrorSourceType = RUMErrorEvent.Error.SourceType

internal extension RUMErrorSourceType {
    static func extract(from attributes: inout [AttributeKey: AttributeValue]) -> RUMErrorSourceType? {
        return attributes
            .removeValue(forKey: CrossPlatformAttributes.errorSourceType)?
            .dd.decode()
            .flatMap {
                RUMErrorEvent.Error.SourceType(rawValue: $0)
            }
    }
}

internal enum RUMInternalErrorSource: String, Decodable {
    case custom
    case source
    case network
    case webview
    case logger
    case console

    init(_ errorSource: RUMErrorSource) {
        switch errorSource {
        case .custom: self = .custom
        case .source: self = .source
        case .network: self = .network
        case .webview: self = .webview
        case .console: self = .console
        case .logger: self = .logger
        }
    }
}

/// A mobile-specific category of the error. It provides a high-level grouping for different types of errors.
internal typealias RUMErrorCategory = RUMErrorEvent.Error.Category

/// Exposes monitor state for readers that operate outside the `RUMCommand` pipeline
/// (e.g. the timer-driven `TimeseriesSessionCollector`), which otherwise have no access to
/// `RUMSessionScope`'s own session lifetime rules.
internal protocol RUMActiveContextReader: AnyObject {
    /// Whether the session identified by `sessionID` has expired (exceeded its max duration or inactivity
    /// timeout) as of now, evaluated against a live, single source of truth instead of a shadow copy of
    /// that state. Session lifetime is measured on a monotonic clock owned by the conformer, so there is no
    /// caller-supplied time to pass. Returns `false` if `sessionID` doesn't match the currently active
    /// session (e.g. a session transition is still propagating), so callers should treat that as "skip the
    /// check for now", not "not expired". Conformers must guarantee this is safe to call from any thread.
    func isSessionExpired(sessionID: String) -> Bool
}

internal class Monitor: RUMCommandSubscriber {
    /// RUM feature scope.
    let featureScope: FeatureScope
    let applicationScope: RUMApplicationScope
    let dateProvider: DateProvider

    @ReadWriteLock
    private(set) var debugging: RUMDebugging? = nil

    @ReadWriteLock
    private var attributes: [AttributeKey: AttributeValue] = [:]

    @ReadWriteLock
    private var sessionActivitySnapshot: (sessionID: String?, sessionStart: TimeInterval?, lastInteraction: TimeInterval?) = (nil, nil, nil)

    private let replayState: HasReplayMessageReceiver?
    private let fatalErrorContext: FatalErrorContextNotifying
    private let rumUUIDGenerator: RUMUUIDGenerator
    private let telemetry: Telemetry

    init(
        dependencies: RUMScopeDependencies,
        dateProvider: DateProvider,
        replayState: HasReplayMessageReceiver? = nil
    ) {
        self.replayState = replayState
        self.featureScope = dependencies.featureScope
        self.applicationScope = RUMApplicationScope(dependencies: dependencies)
        self.dateProvider = dateProvider
        self.fatalErrorContext = dependencies.fatalErrorContext
        self.rumUUIDGenerator = dependencies.rumUUIDGenerator
        self.telemetry = dependencies.telemetry
    }

    func process(command: RUMCommand) {
        var command = command
        // Preserve captured monotonic time through the Core queue and launch-reason buffering. Queue latency
        // must not make a command issued before expiry lose its original session.
        let monotonicTime = applicationScope.dependencies.monotonicClock.elapsedTime
        command.globalAttributes = attributes
        // process command in event context
        featureScope.eventWriteContext { [weak self] context, writer in
            guard let self = self else {
                return
            }

            let transformedCommand = self.transform(command: command)

            // Record the replay state this command sees before processing it, as it may end or pause the session,
            // which flushes the collector before the context message bus delivers that state.
            self.replayState?.update(from: context)

            _ = self.applicationScope.process(command: transformedCommand, monotonicTime: monotonicTime, context: context, writer: writer)

            if let debugging = self.debugging {
                debugging.debug(applicationScope: self.applicationScope)
            }

            if let activeSession = self.applicationScope.activeSession {
                self.sessionActivitySnapshot = (
                    sessionID: activeSession.sessionUUID.toRUMDataFormat,
                    sessionStart: activeSession.sessionStart,
                    lastInteraction: activeSession.lastInteraction
                )
                // A delayed interaction can keep this session alive after sampling self-stopped.
                // Publish its activity snapshot first so the collector observes the refreshed lifetime.
                if command.isUserInteraction && context.applicationStateHistory.currentState.isRunningInForeground {
                    self.applicationScope.dependencies.timeseriesCollector?.noteActivity(sessionID: activeSession.sessionUUID.toRUMDataFormat)
                }
            } else {
                self.sessionActivitySnapshot = (nil, nil, nil)
            }
        }

        // update the core context with rum context
        featureScope.set(
            context: { [weak self] () -> RUMCoreContext? in
                guard let self = self else {
                    return nil
                }

                guard let activeSession = self.applicationScope.activeSession else {
                    return nil
                }

                let activeViewScope = activeSession.viewScopes.last(where: { $0.isActiveView })
                let context = activeViewScope?.context ?? activeSession.context

                return RUMCoreContext(
                    applicationID: context.rumApplicationID,
                    sessionID: context.sessionID.toRUMDataFormat,
                    sessionSampler: activeSession.sampler,
                    viewID: context.activeViewID?.toRUMDataFormat,
                    userActionID: context.activeUserActionID?.toRUMDataFormat,
                    viewServerTimeOffset: activeViewScope?.serverTimeOffset,
                    viewPath: context.activeViewPath,
                    viewName: context.activeViewName
                )
            }
        )
    }

    // TODO: RUMM-896
    // transform() is extracted from process since process() cannot be tested currently
    // once we can mock ApplicationScope, we can test process()
    // then we can remove transform()
    //
    // NOTE: transform() calls self.rumAttributes outside of queue
    // therefore it should be removed once process() is testable
    func transform(command: RUMCommand) -> RUMCommand {
        var mutableCommand = command

        if let customTimestampInMilliseconds: Int64 = mutableCommand.attributes.removeValue(forKey: CrossPlatformAttributes.timestampInMilliseconds)?.dd.decode() {
            let customTimeInterval = TimeInterval.ddFromMilliseconds( customTimestampInMilliseconds)
            mutableCommand.time = Date(timeIntervalSince1970: customTimeInterval)
        }

        return mutableCommand
    }

    private func didUpdateAttributes() {
        fatalErrorContext.globalAttributes = attributes
    }
}

extension Monitor: RUMActiveContextReader {
    func isSessionExpired(sessionID: String) -> Bool {
        let activity = sessionActivitySnapshot
        guard activity.sessionID == sessionID,
              let sessionStart = activity.sessionStart,
              let lastInteraction = activity.lastInteraction else {
            return false
        }
        let now = applicationScope.dependencies.monotonicClock.elapsedTime
        return RUMSessionScope.hasExpired(sessionStart: sessionStart, now: now)
            || RUMSessionScope.hasTimedOut(lastInteraction: lastInteraction, now: now)
    }
}

/// Declares `Monitor` conformance to public `RUMMonitorProtocol`.
extension Monitor: RUMMonitorProtocol {
    // MARK: - attributes

    func addAttribute(forKey key: AttributeKey, value: AttributeValue) {
        _attributes.mutate { $0[key] = value }
        self.didUpdateAttributes()
    }

    func addAttributes(_ attributes: [AttributeKey: AttributeValue]) {
        _attributes.mutate { $0.merge(attributes) { $1 } }
        self.didUpdateAttributes()
    }

    func removeAttribute(forKey key: AttributeKey) {
        _attributes.mutate { $0[key] = nil }
        self.didUpdateAttributes()
    }

    func removeAttributes(forKeys keys: [AttributeKey]) {
        _attributes.mutate { attributes in
            keys.forEach { key in attributes.removeValue(forKey: key) }
        }
        self.didUpdateAttributes()
    }

    // MARK: - session

    func currentSessionID(completion: @escaping (String?) -> Void) {
        // Synchronise it through the context thread to make sure we return the correct
        // sessionID after all other events have been processed (also on the context thread):
        featureScope.context { [weak self] _ in
            guard let activeSession = self?.applicationScope.activeSession else {
                completion(nil)
                return
            }

            var sessionIdValue: String? = nil
            if activeSession.sampler.isSampled, activeSession.sessionUUID != .nullUUID {
                sessionIdValue = activeSession.sessionUUID.toRUMDataFormat
            }

            completion(sessionIdValue)
        }
    }

    func stopSession() {
        telemetry.usage(event: .stopSession)
        process(command: RUMStopSessionCommand(time: dateProvider.now))
    }

    func reportAppFullyDisplayed() {
        process(command: RUMTimeToFullDisplayCommand(time: dateProvider.now))
    }

    // MARK: - errors

    func addError(message: String, type: String?, stack: String?, source: RUMErrorSource, attributes: [AttributeKey: AttributeValue], file: StaticString?, line: UInt?) {
        let stack: String? = stack ?? {
            if let file = file,
               let fileName = "\(file)".split(separator: "/").last,
               let line = line {
                return "\(fileName):\(line)"
            }
            return nil
        }()
        process(
            command: RUMAddCurrentViewErrorCommand(
                time: dateProvider.now,
                message: message,
                type: type,
                stack: stack,
                source: RUMInternalErrorSource(source),
                globalAttributes: self.attributes,
                attributes: attributes,
                completionHandler: NOPCompletionHandler
            )
        )
    }

    func addError(error: Error, source: RUMErrorSource, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMAddCurrentViewErrorCommand(
                time: dateProvider.now,
                error: error,
                source: RUMInternalErrorSource(source),
                globalAttributes: self.attributes,
                attributes: attributes,
                completionHandler: NOPCompletionHandler
            )
        )
    }

    // MARK: - resources

    func startResource(key: String, request: URLRequest, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStartResourceCommand(
                resourceKey: key,
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                url: request.url?.absoluteString ?? "unknown_url",
                httpMethod: RUMMethod(httpMethod: request.httpMethod),
                kind: RUMResourceType(request: request),
                spanContext: nil
            )
        )
    }

    func startResource(key: String, url: URL, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStartResourceCommand(
                resourceKey: key,
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                url: url.absoluteString,
                httpMethod: .get,
                kind: nil,
                spanContext: nil
            )
        )
    }

    func startResource(key: String, httpMethod: RUMMethod, urlString: String, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStartResourceCommand(
                resourceKey: key,
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                url: urlString,
                httpMethod: httpMethod,
                kind: nil,
                spanContext: nil
            )
        )
    }

    func addResourceMetrics(key: String, metrics: URLSessionTaskMetrics, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMAddResourceMetricsCommand(
                resourceKey: key,
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                metrics: ResourceMetrics(taskMetrics: metrics)
            )
        )
    }

    func stopResource(key: String, response: URLResponse, size: Int64?, attributes: [AttributeKey: AttributeValue]) {
        let resourceKind: RUMResourceType
        var statusCode: Int?

        if let response = response as? HTTPURLResponse {
            resourceKind = RUMResourceType(response: response)
            statusCode = response.statusCode
        } else {
            resourceKind = .xhr
        }

        process(
            command: RUMStopResourceCommand(
                resourceKey: key,
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                kind: resourceKind,
                httpStatusCode: statusCode,
                size: size
            )
        )
    }

    func stopResource(key: String, statusCode: Int?, kind: RUMResourceType, size: Int64?, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStopResourceCommand(
                resourceKey: key,
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                kind: kind,
                httpStatusCode: statusCode,
                size: size
            )
        )
    }

    func stopResourceWithError(key: String, error: Error, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStopResourceWithErrorCommand(
                resourceKey: key,
                time: dateProvider.now,
                error: error,
                source: .network,
                httpStatusCode: (response as? HTTPURLResponse)?.statusCode,
                globalAttributes: self.attributes,
                attributes: attributes
            )
        )
    }

    func stopResourceWithError(key: String, message: String, type: String?, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) {
        stopResourceWithError(key: key, message: message, type: type, stack: nil, response: response, attributes: attributes)
    }

    func stopResourceWithError(key: String, message: String, type: String?, stack: String?, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStopResourceWithErrorCommand(
                resourceKey: key,
                time: dateProvider.now,
                message: message,
                type: type,
                stack: stack,
                source: .network,
                httpStatusCode: (response as? HTTPURLResponse)?.statusCode,
                globalAttributes: self.attributes,
                attributes: attributes
            )
        )
    }

    func startResource(resourceKey: String, request: URLRequest, attributes: [AttributeKey: AttributeValue]) {
        startResource(key: resourceKey, request: request, attributes: attributes)
    }

    func startResource(resourceKey: String, url: URL, attributes: [AttributeKey: AttributeValue]) {
        startResource(key: resourceKey, url: url, attributes: attributes)
    }

    func startResource(resourceKey: String, httpMethod: RUMMethod, urlString: String, attributes: [AttributeKey: AttributeValue]) {
        startResource(key: resourceKey, httpMethod: httpMethod, urlString: urlString, attributes: attributes)
    }

    func addResourceMetrics(resourceKey: String, metrics: URLSessionTaskMetrics, attributes: [AttributeKey: AttributeValue]) {
        addResourceMetrics(key: resourceKey, metrics: metrics, attributes: attributes)
    }

    func stopResource(resourceKey: String, response: URLResponse, size: Int64?, attributes: [AttributeKey: AttributeValue]) {
        stopResource(key: resourceKey, response: response, size: size, attributes: attributes)
    }

    func stopResource(resourceKey: String, statusCode: Int?, kind: RUMResourceType, size: Int64?, attributes: [AttributeKey: AttributeValue]) {
        stopResource(key: resourceKey, statusCode: statusCode, kind: kind, size: size, attributes: attributes)
    }

    func stopResourceWithError(resourceKey: String, error: Error, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) {
        stopResourceWithError(key: resourceKey, error: error, response: response, attributes: attributes)
    }

    func stopResourceWithError(resourceKey: String, message: String, type: String?, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) {
        stopResourceWithError(key: resourceKey, message: message, type: type, response: response, attributes: attributes)
    }

    func stopResourceWithError(resourceKey: String, message: String, type: String?, stack: String?, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) {
        stopResourceWithError(key: resourceKey, message: message, type: type, stack: stack, response: response, attributes: attributes)
    }

    // MARK: - actions

    func addAction(type: RUMActionType, name: String, attributes: [AttributeKey: AttributeValue]) {
        telemetry.usage(event: .addAction)
        process(
            command: RUMAddUserActionCommand(
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                instrumentation: .manual,
                actionType: type,
                name: name
            )
        )
    }

    func startAction(type: RUMActionType, name: String, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStartUserActionCommand(
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                instrumentation: .manual,
                actionType: type,
                name: name
            )
        )
    }

    func stopAction(type: RUMActionType, name: String?, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStopUserActionCommand(
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                actionType: type,
                name: name
            )
        )
    }

    // MARK: - feature flags

    func addFeatureFlagEvaluation(name: String, value: Encodable) {
        process(
            command: RUMAddFeatureFlagEvaluationCommand(
                time: dateProvider.now,
                name: name,
                value: value
            )
        )
    }

    // MARK: - Feature Operations

    func startOperation(name: String, operationKey: String?, attributes: [AttributeKey: AttributeValue], options: OperationOptions?) {
        DD.logger.debug("Feature Operation `\(name)`\(instanceSuffix(operationKey)) started")

        telemetry.usage(event: .addOperationStepVital(.init(actionType: .start)))

        process(
            command: RUMOperationStepVitalCommand(
                vitalId: rumUUIDGenerator.generateUnique().toRUMDataFormat,
                name: name,
                operationKey: operationKey,
                stepType: .start,
                failureReason: nil,
                options: options,
                time: dateProvider.now,
                attributes: attributes
            )
        )
    }

    func startFeatureOperation(name: String, operationKey: String?, attributes: [AttributeKey: AttributeValue]) {
        startOperation(name: name, operationKey: operationKey, attributes: attributes, options: nil)
    }

    func succeedOperation(name: String, operationKey: String?, attributes: [AttributeKey: AttributeValue]) {
        DD.logger.debug("Feature Operation `\(name)`\(instanceSuffix(operationKey)) successfully ended")

        telemetry.usage(event: .addOperationStepVital(.init(actionType: .succeed)))

        process(
            command: RUMOperationStepVitalCommand(
                vitalId: rumUUIDGenerator.generateUnique().toRUMDataFormat,
                name: name,
                operationKey: operationKey,
                stepType: .end,
                failureReason: nil,
                time: dateProvider.now,
                attributes: attributes
            )
        )
    }

    func succeedFeatureOperation(name: String, operationKey: String?, attributes: [AttributeKey: AttributeValue]) {
        succeedOperation(name: name, operationKey: operationKey, attributes: attributes)
    }

    func failOperation(name: String, operationKey: String?, reason: RUMFeatureOperationFailureReason, attributes: [AttributeKey: AttributeValue]) {
        DD.logger.debug("Feature Operation `\(name)`\(instanceSuffix(operationKey)) unsuccessfully ended with the following failure reason: \(reason.rawValue)")

        telemetry.usage(event: .addOperationStepVital(.init(actionType: .fail)))

        process(
            command: RUMOperationStepVitalCommand(
                vitalId: rumUUIDGenerator.generateUnique().toRUMDataFormat,
                name: name,
                operationKey: operationKey,
                stepType: .end,
                failureReason: reason,
                time: dateProvider.now,
                attributes: attributes
            )
        )
    }

    func failFeatureOperation(name: String, operationKey: String?, reason: RUMFeatureOperationFailureReason, attributes: [AttributeKey: AttributeValue]) {
        failOperation(name: name, operationKey: operationKey, reason: reason, attributes: attributes)
    }

    private func instanceSuffix(_ operationKey: String?) -> String {
        guard let operationKey = operationKey else {
            return ""
        }
        return " (instance `\(operationKey)`)"
    }

    // MARK: - debugging

    var debug: Bool {
        set {
            debugging = newValue ? RUMDebugging() : nil

            // Synchronise `debug(applicationScope:)` through the context thread to make sure it can safely
            // read `scopes` after all events have been processed (also on the context thread):
            featureScope.context { [weak self] _ in
                guard let self = self else {
                    return
                }
                self.debugging?.debug(applicationScope: self.applicationScope)
            }
        }
        get {
            debugging != nil
        }
    }

    // MARK: - Internal

    func addError(
        error: Error,
        source: RUMErrorSource,
        attributes: [AttributeKey: AttributeValue],
        completionHandler: @escaping CompletionHandler
    ) {
        process(
            command: RUMAddCurrentViewErrorCommand(
                time: dateProvider.now,
                error: error,
                source: RUMInternalErrorSource(source),
                globalAttributes: self.attributes,
                attributes: attributes,
                completionHandler: completionHandler
            )
        )
    }
}

// MARK: - View

/// Declares `Monitor` conformance to public `RUMMonitorViewProtocol`.
extension Monitor: RUMMonitorViewProtocol {
    func addViewAttribute(forKey key: AttributeKey, value: AttributeValue) {
        process(
            command: RUMAddViewAttributesCommand(
                time: dateProvider.now,
                attributes: [key: value]
            )
        )
    }

    func addViewAttributes(_ attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMAddViewAttributesCommand(
                time: dateProvider.now,
                attributes: attributes
            )
        )
    }

    func removeViewAttribute(forKey key: AttributeKey) {
        process(
            command: RUMRemoveViewAttributesCommand(
                time: dateProvider.now,
                keysToRemove: [key]
            )
        )
    }

    func removeViewAttributes(forKeys keys: [AttributeKey]) {
        process(
            command: RUMRemoveViewAttributesCommand(
                time: dateProvider.now,
                keysToRemove: keys
            )
        )
    }

    #if !os(watchOS)
    func startView(viewController: DDViewController, name: String?, attributes: [AttributeKey: AttributeValue]) {
        telemetry.usage(event: .startView)
        process(
            command: RUMStartViewCommand(
                time: dateProvider.now,
                identity: ViewIdentifier(viewController),
                name: name ?? viewController.canonicalClassName,
                path: viewController.canonicalClassName,
                globalAttributes: self.attributes,
                attributes: attributes,
                instrumentationType: .manual
            )
        )
    }

    func stopView(viewController: DDViewController, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStopViewCommand(
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                identity: ViewIdentifier(viewController)
            )
        )
    }
    #endif

    func startView(key: String, name: String?, attributes: [AttributeKey: AttributeValue]) {
        telemetry.usage(event: .startView)
        process(
            command: RUMStartViewCommand(
                time: dateProvider.now,
                identity: ViewIdentifier(key),
                name: name ?? key,
                path: key,
                globalAttributes: self.attributes,
                attributes: attributes,
                instrumentationType: .manual
            )
        )
    }

    func stopView(key: String, attributes: [AttributeKey: AttributeValue]) {
        process(
            command: RUMStopViewCommand(
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: attributes,
                identity: ViewIdentifier(key)
            )
        )
    }

    func addTiming(name: String) {
        process(
            command: RUMAddViewTimingCommand(
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: [:],
                timingName: name
            )
        )
    }

    func addViewLoadingTime(overwrite: Bool) {
        process(
            command: RUMAddViewLoadingTime(
                time: dateProvider.now,
                globalAttributes: self.attributes,
                attributes: [:],
                overwrite: overwrite
            )
        )
    }
}

/// An internal interface of RUM monitor.
extension Monitor {
    /// Performs initial work in RUM monitor.
    func notifySDKInit() {
        process(
            command: RUMSDKInitCommand(time: dateProvider.now)
        )
    }

    func addError(
        message: String,
        type: String?,
        stack: String?,
        source: RUMInternalErrorSource,
        attributes: [AttributeKey: AttributeValue]
    ) {
        process(
            command: RUMAddCurrentViewErrorCommand(
                time: dateProvider.now,
                message: message,
                type: type,
                stack: stack,
                source: source,
                globalAttributes: self.attributes,
                attributes: attributes,
                completionHandler: NOPCompletionHandler
            )
        )
    }
}
