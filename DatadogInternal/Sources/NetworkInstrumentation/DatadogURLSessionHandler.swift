/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import Foundation

/// Defines which `DatadogURLSessionHandler` owns a request that several handlers record.
///
/// A request carries a single trace context. Among the handlers that record a request, only the one with the
/// highest precedence injects tracing headers into it.
public enum URLSessionHandlerPrecedence: Int, Comparable {
    /// The handler records requests as APM spans.
    case trace = 0
    /// The handler records requests as RUM Resources. The RUM backend creates the APM span from the RUM Resource,
    /// so this handler takes precedence.
    case rum = 1

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// An interface for processing `URLSession` task interceptions.
public protocol DatadogURLSessionHandler {
    /// The precedence of this handler when several handlers record the same request.
    var precedence: URLSessionHandlerPrecedence { get }

    /// Tells if this handler records the given request.
    ///
    /// Of all handlers recording a first-party request, only the one with the highest `precedence` is asked to
    /// modify it, so the request carries a single trace context.
    ///
    /// - Parameter request: The request to check.
    /// - Returns: `true` if this handler records the request.
    func records(request: URLRequest) -> Bool

    /// Modifies the provided request by injecting trace headers.
    ///
    /// - Parameters:
    ///   - request: The request to be modified.
    ///   - headerTypes: The types of tracing headers to inject into the request.
    ///   - networkContext: The context around the network request
    /// - Returns: A tuple containing the modified request, the injected TraceContext and optional captured state.
    ///            If no trace is injected (e.g., due to sampling), the returned request remains unmodified, and the trace context will be `nil`.
    func modify(request: URLRequest, headerTypes: Set<TracingHeaderType>, networkContext: NetworkContext?) -> (URLRequest, TraceContext?, URLSessionHandlerCapturedState?)

    /// Notifies the handler that the interception has started.
    ///
    /// - Parameters:
    ///   - interception: The URLSession task interception.
    ///   - capturedStates: Captured states optionally provided by the session handler.
    func interceptionDidStart(interception: URLSessionTaskInterception, capturedStates: [any URLSessionHandlerCapturedState])

    /// Notifies the handler that the interception has completed.
    ///
    /// - Parameter interception: The URLSession task interception.
    func interceptionDidComplete(interception: URLSessionTaskInterception)
}

/// Provides a way for session handlers to obtain data during the ``DatadogURLSessionHandler.modify(request:headerTypes:networkContext:)`` call
/// and pass it to ``DatadogURLSessionHandler.interceptionDidStart(interception:capturedStates:)``.
///
/// This is useful when a piece of data needs to be obtained synchronously inside a session handler, and
/// passed to the asynchronous process of setting up the interception that can run on a different thread.
public protocol URLSessionHandlerCapturedState { }

extension DatadogCoreProtocol {
    /// Core extension for registering `URLSession` handlers.
    ///
    /// - Parameter urlSessionHandler: The `URLSession` handler to register.
    public func register(urlSessionHandler: DatadogURLSessionHandler) throws {
        if let feature = get(feature: NetworkInstrumentationFeature.self) {
            feature.add(handler: urlSessionHandler)
        } else {
            let feature = NetworkInstrumentationFeature(configuration: .init())
            feature.add(handler: urlSessionHandler)
            try register(feature: feature)
        }
    }
}

@_spi(Internal)
extension DatadogCoreProtocol {
    /// Registers the `URLSession` instrumentation configuration shared by all handlers.
    ///
    /// It must be registered before any `URLSession` handler, when the SDK is initialized. The remote `trace`
    /// namespace, if any, is applied on top of the in-code configuration (see `URLSessionInstrumentation.resolve(_:applying:)`).
    /// Nothing is registered when neither the in-code nor the remote configuration sets it.
    ///
    /// - Parameter urlSessionInstrumentation: The in-code configuration, or `nil` if none was set.
    public func register(urlSessionInstrumentation configuration: URLSessionInstrumentation?) throws {
        guard get(feature: NetworkInstrumentationFeature.self) == nil else {
            throw InternalError(description: "URLSession instrumentation is already configured.")
        }
        guard let resolved = URLSessionInstrumentation.resolve(configuration, applying: remoteConfiguration?.trace) else {
            return
        }
        try register(feature: NetworkInstrumentationFeature(configuration: resolved))
    }

    /// The `URLSession` instrumentation configuration shared by all handlers.
    ///
    /// Returns the default configuration (no first-party hosts, no detailed timings) if none was registered.
    public var urlSessionInstrumentation: URLSessionInstrumentation {
        self.get(feature: NetworkInstrumentationFeature.self)?.configuration ?? .init()
    }

    /// Whether a feature tracks `URLSession` requests, i.e. registered a `URLSession` handler.
    public var isTrackingURLSession: Bool {
        self.get(feature: NetworkInstrumentationFeature.self)?.handlers.isEmpty == false
    }
}

/// Implemented by handlers that support distributed tracing.
public protocol DatadogURLSessionHandlerSupportingDistributedTracing: DatadogURLSessionHandler {
    /// The currently configured distributed tracing sample rate. `nil` if distributed tracing (first part hosts tracing) is not configured.
    var distributedTracingSampleRate: SampleRate? { get }
}
