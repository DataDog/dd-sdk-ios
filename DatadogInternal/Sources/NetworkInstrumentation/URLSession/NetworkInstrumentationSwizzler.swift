/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Swizzles `URLSession*` methods.
internal final class NetworkInstrumentationSwizzler {
    let urlSessionSwizzler: URLSessionSwizzler
    let urlSessionTaskSwizzler: URLSessionTaskSwizzler
    let urlSessionTaskStateSwizzler: URLSessionTaskStateSwizzler

    init() {
        let lock = NSRecursiveLock()
        urlSessionSwizzler = URLSessionSwizzler(lock: lock)
        urlSessionTaskSwizzler = URLSessionTaskSwizzler(lock: lock)
        urlSessionTaskStateSwizzler = URLSessionTaskStateSwizzler(lock: lock)
    }

    /// Swizzles `URLSession.dataTask(with:completionHandler:)` methods (with `URL` and `URLRequest`).
    func swizzle(
        interceptCompletionHandler: @escaping (URLSessionTask, Data?, Error?) -> Void,
        didReceive: @escaping (URLSessionTask, Data) -> Void
    ) throws {
        try urlSessionSwizzler.swizzle(
            interceptCompletionHandler: interceptCompletionHandler,
            didReceive: didReceive
        )
    }

    /// Swizzles `URLSessionTask.resume()` method.
    func swizzle(
        interceptResume: @escaping (URLSessionTask) -> Void
    ) throws {
        try urlSessionTaskSwizzler.swizzle(interceptResume: interceptResume)
    }

    /// Swizzles `URLSessionTask.setState:` method.
    func swizzle(
        interceptSetState: @escaping (URLSessionTask, Int) -> Void
    ) throws {
        try urlSessionTaskStateSwizzler.swizzle(interceptSetState: interceptSetState)
    }

    /// Unswizzles all.
    func unswizzle() {
        urlSessionSwizzler.unswizzle()
        urlSessionTaskSwizzler.unswizzle()
        urlSessionTaskStateSwizzler.unswizzle()
    }
}
