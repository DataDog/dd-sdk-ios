/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import ObjectiveC

/// Monotonic clock in nanoseconds. It does not advance while the system sleeps.
@inline(__always)
func nowNs() -> UInt64 {
    clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
}

/// Records when the SDK sends the precompute request and when the response arrives.
///
/// The released SDK has no public hook for these points, so the probe swizzles
/// `-[NSURLSession dataTaskWithRequest:completionHandler:]` and filters on the request path.
/// The cost is one string check per request. It does not run during flag evaluations.
final class NetworkProbe {
    struct Exchange {
        var requestSentNs: UInt64
        var responseReceivedNs: UInt64?
        var statusCode: Int?
        var bodyBytes: Int?
        var headers: [String: String] = [:]
        var error: String?
    }

    static let shared = NetworkProbe()
    static let pathMarker = "precompute-assignments"

    private let lock = NSLock()
    private var exchanges: [Exchange] = []

    static func install() {
        let selector = NSSelectorFromString("dataTaskWithRequest:completionHandler:")
        let swizzledSelector = #selector(URLSession.bench_dataTask(with:completionHandler:))
        // Sessions are instances of a private subclass, which can override the method.
        let cls: AnyClass = type(of: URLSession(configuration: .ephemeral))
        guard let original = class_getInstanceMethod(cls, selector),
              let swizzled = class_getInstanceMethod(URLSession.self, swizzledSelector) else {
            return
        }
        if class_addMethod(cls, selector, method_getImplementation(swizzled), method_getTypeEncoding(swizzled)) {
            class_replaceMethod(cls, swizzledSelector, method_getImplementation(original), method_getTypeEncoding(original))
        } else {
            method_exchangeImplementations(original, swizzled)
        }
    }

    func begin() -> Int {
        lock.lock()
        defer { lock.unlock() }
        exchanges.append(Exchange(requestSentNs: nowNs()))
        return exchanges.count - 1
    }

    func end(_ index: Int, data: Data?, response: URLResponse?, error: Error?) {
        let t = nowNs()
        lock.lock()
        defer { lock.unlock() }
        exchanges[index].responseReceivedNs = t
        exchanges[index].bodyBytes = data?.count
        if let http = response as? HTTPURLResponse {
            exchanges[index].statusCode = http.statusCode
            for (key, value) in http.allHeaderFields {
                guard let name = (key as? String)?.lowercased(), let value = value as? String else { continue }
                if Self.isReportedHeader(name) {
                    exchanges[index].headers[name] = value
                }
            }
        }
        if let error {
            exchanges[index].error = String(describing: type(of: error)) + ":" + (error as NSError).code.description
        }
    }

    func snapshot() -> [Exchange] {
        lock.lock()
        defer { lock.unlock() }
        return exchanges
    }

    /// Headers that can show the edge cache result. Other headers are not kept.
    private static func isReportedHeader(_ name: String) -> Bool {
        let exact = ["age", "via", "content-length", "content-encoding", "server-timing", "x-timer"]
        let markers = ["cache", "served-by", "fastly", "cdn"]
        return exact.contains(name) || markers.contains { name.contains($0) }
    }
}

extension URLSession {
    @objc dynamic func bench_dataTask(
        with request: URLRequest,
        completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void
    ) -> URLSessionDataTask {
        guard request.url?.path.contains(NetworkProbe.pathMarker) == true else {
            // After the swizzle this calls the original implementation.
            return bench_dataTask(with: request, completionHandler: completionHandler)
        }
        let index = NetworkProbe.shared.begin()
        return bench_dataTask(with: request) { data, response, error in
            NetworkProbe.shared.end(index, data: data, response: response, error: error)
            completionHandler(data, response, error)
        }
    }
}
