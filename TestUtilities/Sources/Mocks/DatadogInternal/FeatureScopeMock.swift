/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

public final class FeatureScopeMock: FeatureScope, @unchecked Sendable {
    private struct DeferredEventWriteContext {
        let bypassConsent: Bool
        let block: (DatadogContext, Writer) -> Void
    }

    private struct EventWriterMock: Writer {
        weak var scope: FeatureScopeMock?
        let bypassConsent: Bool

        func write<T, M>(value: T, metadata: M?, completion: @escaping CompletionHandler) where T: Encodable, M: Encodable {
            scope?.events.append((value, metadata, bypassConsent))
            completion()
        }
    }

    @ReadWriteLock
    public var contextMock: DatadogContext
    @ReadWriteLock
    private var events: [(event: Encodable, metadata: Encodable?, bypassConsent: Bool)] = []
    @ReadWriteLock
    private var messages: [FeatureMessage] = []
    @ReadWriteLock
    private var deferredEventWriteContexts: [DeferredEventWriteContext] = []
    private let shouldDeferEventWriteContext: Bool
    @ReadWriteLock
    private var deferredContexts: [(DatadogContext) -> Void] = []
    private let shouldDeferContext: Bool
    public let dataStore: DataStore
    /// Called when an event write context is requested, before its block runs.
    public var onEventWriteContext: (() -> Void)?

    public init(
        context: DatadogContext = .mockAny(),
        dataStore: DataStore = DataStoreMock(),
        deferEventWriteContext: Bool = false,
        deferContext: Bool = false
    ) {
        self.contextMock = context
        self.dataStore = dataStore
        self.shouldDeferEventWriteContext = deferEventWriteContext
        self.shouldDeferContext = deferContext
    }

    public func eventWriteContext(bypassConsent: Bool, _ block: @escaping (DatadogContext, Writer) -> Void) {
        onEventWriteContext?()
        guard shouldDeferEventWriteContext else {
            block(contextMock, EventWriterMock(scope: self, bypassConsent: bypassConsent))
            return
        }

        deferredEventWriteContexts.append(.init(bypassConsent: bypassConsent, block: block))
    }

    public func flushDeferredEventWriteContexts() {
        let deferredEventWriteContexts = self.deferredEventWriteContexts
        self.deferredEventWriteContexts.removeAll()

        deferredEventWriteContexts.forEach {
            $0.block(contextMock, EventWriterMock(scope: self, bypassConsent: $0.bypassConsent))
        }
    }

    public func context(_ block: @escaping (DatadogContext) -> Void) {
        guard shouldDeferContext else {
            block(contextMock)
            return
        }

        _deferredContexts.mutate { $0.append(block) }
    }

    public func flushDeferredContexts() {
        var deferredContexts: [(DatadogContext) -> Void] = []
        _deferredContexts.mutate { contexts in
            deferredContexts = contexts
            contexts.removeAll()
        }

        deferredContexts.forEach { $0(contextMock) }
    }

    public var telemetry: Telemetry { telemetryMock }

    public func send(message: FeatureMessage, else fallback: @escaping () -> Void) {
        messages.append(message)
    }
    public func set<Context>(context: @escaping () -> Context?) where Context: AdditionalContext {
        contextMock.set(additionalContext: context())
    }

    public func set(anonymousId: String?) {
        self.anonymousId = anonymousId
    }

    // MARK: - Side Effects Observation

    /// Retrieve anonymous events written through Even Write Context API.
    public var eventsWritten: [Encodable] { events.map { $0.event } }

    /// Retrieve typed events written through Even Write Context API.
    public func eventsWritten<T>(ofType type: T.Type = T.self) -> [T] where T: Encodable {
        return events.compactMap { $0.event as? T }
    }

    // swiftlint:disable function_default_parameter_at_end
    /// Retrieve typed events written through Even Write Context API with given `bypassConsent` flag.
    public func eventsWritten<T>(
        ofType type: T.Type = T.self,
        withBypassConsent bypassConsent: Bool
    ) -> [T] where T: Encodable {
        return events.filter { $0.bypassConsent == bypassConsent }.compactMap { $0.event as? T }
    }
    // swiftlint:enable function_default_parameter_at_end

    /// Retrieve data written in Data Store.
    public var dataStoreMock: DataStoreMock {
        guard let dataStoreMock = dataStore as? DataStoreMock else {
            preconditionFailure("FeatureScopeMock initialized with a non-DataStoreMock store")
        }
        return dataStoreMock
    }

    /// Retrieve telemetries sent to Telemetry endpoint.
    public let telemetryMock = TelemetryMock()

    /// Retrieve messages sent over Message Bus.
    public func messagesSent() -> [FeatureMessage] {
        return messages
    }

    /// Retrieve last set anonymous ID.
    public private(set) var anonymousId: String?
}
