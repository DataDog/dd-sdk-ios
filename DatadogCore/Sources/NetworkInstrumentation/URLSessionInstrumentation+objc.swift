/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
@_spi(objc)
import DatadogInternal

/// Configuration of URLSession instrumentation, shared by RUM and Trace.
@objc(DDURLSessionInstrumentationConfiguration)
@objcMembers
@_spi(objc)
public final class objc_URLSessionInstrumentationConfiguration: NSObject {
    internal var swiftConfig: URLSessionInstrumentation

    override public init() {
        swiftConfig = .init()
    }

    /// Sets distributed tracing configuration for particular first-party hosts.
    public func setFirstPartyHostsTracing(_ firstPartyHostsTracing: objc_URLSessionInstrumentationFirstPartyHostsTracing) {
        swiftConfig.firstPartyHostsTracing = firstPartyHostsTracing.swiftType
    }

    /// Determines if detailed timings (DNS, Connection, SSL, First Byte, Download) are collected for network requests.
    ///
    /// Default: `false`.
    public var trackDetailedTimings: Bool {
        set { swiftConfig.trackDetailedTimings = newValue }
        get { swiftConfig.trackDetailedTimings }
    }
}

/// Defines configuration for first-party hosts in distributed tracing.
@objc(DDURLSessionInstrumentationFirstPartyHostsTracing)
@objcMembers
@_spi(objc)
public final class objc_URLSessionInstrumentationFirstPartyHostsTracing: NSObject {
    internal var swiftType: URLSessionInstrumentation.FirstPartyHostsTracing

    public init(hostsWithHeaderTypes: [String: Set<objc_TracingHeaderType>]) {
        let swiftHostsWithHeaders = hostsWithHeaderTypes.mapValues { headerTypes in Set(headerTypes.map { $0.swiftType }) }
        swiftType = .traceWithHeaders(hostsWithHeaders: swiftHostsWithHeaders)
    }

    public init(hostsWithHeaderTypes: [String: Set<objc_TracingHeaderType>], sampleRate: Float) {
        let swiftHostsWithHeaders = hostsWithHeaderTypes.mapValues { headerTypes in Set(headerTypes.map { $0.swiftType }) }
        swiftType = .traceWithHeaders(hostsWithHeaders: swiftHostsWithHeaders, sampleRate: sampleRate)
    }

    public init(hosts: Set<String>) {
        swiftType = .trace(hosts: hosts)
    }

    public init(hosts: Set<String>, sampleRate: Float) {
        swiftType = .trace(hosts: hosts, sampleRate: sampleRate)
    }
}
