/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Swizzles `URLSessionTask.setState:` private method to detect task completion.
///
/// This swizzler is necessary to capture completion for:
/// - Async/await APIs: These use internal delegates that cannot be swizzled
/// - Delegate-less tasks without completion handlers
///
/// By observing state transitions to `Canceling` (2) or `Completed` (3), we can detect
/// when these tasks finish without relying on delegate callbacks or completion handlers.
///
internal final class URLSessionTaskStateSwizzler {
    private let lock: NSLocking
    private var taskSetState: TaskSetState?
    private var nwTaskComplete: NWTaskComplete?
    private var nwTaskCompleteRetryable: NWTaskCompleteRetryable?
    private var nwDelegatelessURLCompletion: NWDelegatelessURLCompletion?
    private var nwDelegatelessRequestCompletion: NWDelegatelessRequestCompletion?

    init(lock: NSLocking = NSLock()) {
        self.lock = lock
    }

    /// Swizzles `URLSessionTask.setState:` method.
    func swizzle(
        interceptSetState: @escaping (URLSessionTask, Int) -> Void
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        taskSetState = try TaskSetState.build()
        taskSetState?.swizzle(intercept: interceptSetState)
        // NWURLSessionTask bypasses setState:; hook into its completion method instead.
        // iOS 26+ uses completeTaskWithError:retryable:; earlier versions use completeTaskWithError:.
        // Both fire only for connection-level errors.
        nwTaskCompleteRetryable = NWTaskCompleteRetryable.build()
        if nwTaskCompleteRetryable != nil {
            nwTaskCompleteRetryable?.swizzle { task, _ in
                interceptSetState(task, URLSessionTask.State.completed.rawValue)
            }
        } else {
            nwTaskComplete = NWTaskComplete.build()
            nwTaskComplete?.swizzle { task, _ in
                interceptSetState(task, URLSessionTask.State.completed.rawValue)
            }
        }
        // Delegate-less NW tasks with HTTP success: inject a synthetic session delegate so
        // NWURLSession calls URLSession:task:didCompleteWithError: at HTTP success.
        nwDelegatelessURLCompletion = NWDelegatelessURLCompletion.build()
        nwDelegatelessURLCompletion?.swizzle(interceptSetState: interceptSetState)
        nwDelegatelessRequestCompletion = NWDelegatelessRequestCompletion.build()
        nwDelegatelessRequestCompletion?.swizzle(interceptSetState: interceptSetState)
    }

    /// Unswizzles all.
    ///
    /// This method is called during deinit.
    func unswizzle() {
        lock.lock()
        taskSetState?.unswizzle()
        nwTaskComplete?.unswizzle()
        nwTaskCompleteRetryable?.unswizzle()
        nwDelegatelessURLCompletion?.unswizzle()
        nwDelegatelessRequestCompletion?.unswizzle()
        lock.unlock()
    }

    deinit {
        unswizzle()
    }

    /// Swizzles `URLSessionTask.setState:` method.
    class TaskSetState: MethodSwizzler<@convention(c) (URLSessionTask, Selector, Int) -> Void, @convention(block) (URLSessionTask, Int) -> Void> {
        private static let selector = NSSelectorFromString("setState:")

        private let method: Method

        static func build() throws -> TaskSetState {
            // RUM-2690: We swizzle private `__NSCFLocalSessionTask` class as it appears to be uniformly used
            // in iOS versions 12.x - 17.x. Swizzling the public `URLSessionTask.resume()` doesn't work in 12.x and 13.x.
            // See https://github.com/DataDog/dd-sdk-ios/pull/1637 for full `URLSessionTask` class dumps in major iOS versions.
            let className = "__NSCFLocalSessionTask"
            guard let klass = NSClassFromString(className) else {
                throw InternalError(description: "Failed to swizzle `URLSessionTask.setState:`: `\(className)` class not found.")
            }
            return try TaskSetState(selector: self.selector, klass: klass)
        }

        private init(selector: Selector, klass: AnyClass) throws {
            self.method = try dd_class_getInstanceMethod(klass, selector)
            super.init()
        }

        func swizzle(intercept: @escaping (URLSessionTask, Int) -> Void) {
            typealias Signature = @convention(block) (URLSessionTask, Int) -> Void
            swizzle(method) { previousImplementation -> Signature in
                return { task, state in
                    intercept(task, state)
                    previousImplementation(task, Self.selector, state)
                }
            }
        }
    }

    /// Swizzles `NWURLSessionTask.completeTaskWithError:` — NW stack completion hook (replaced by `NWTaskCompleteRetryable` on iOS 26+).
    class NWTaskComplete: MethodSwizzler<@convention(c) (URLSessionTask, Selector, Error?) -> Void, @convention(block) (URLSessionTask, Error?) -> Void> {
        private static let selector = NSSelectorFromString("completeTaskWithError:")

        private let method: Method

        /// Returns `nil` if `NWURLSessionTask` is unavailable or if the selector is absent.
        static func build() -> NWTaskComplete? {
            guard let klass = NSClassFromString("NWURLSessionTask") else {
                return nil
            }
            return try? NWTaskComplete(selector: self.selector, klass: klass)
        }

        private init(selector: Selector, klass: AnyClass) throws {
            self.method = try dd_class_getInstanceMethod(klass, selector)
            super.init()
        }

        func swizzle(intercept: @escaping (URLSessionTask, Error?) -> Void) {
            typealias Signature = @convention(block) (URLSessionTask, Error?) -> Void
            swizzle(method) { previousImplementation -> Signature in
                return { task, error in
                    previousImplementation(task, Self.selector, error)
                    intercept(task, error)
                }
            }
        }
    }

    /// Swizzles `NWURLSessionTask.completeTaskWithError:retryable:` — iOS 26+ NW stack completion hook.
    /// iOS 26 added a `retryable: Bool` parameter to the completion signal.
    class NWTaskCompleteRetryable: MethodSwizzler<@convention(c) (URLSessionTask, Selector, Error?, Bool) -> Void, @convention(block) (URLSessionTask, Error?, Bool) -> Void> {
        private static let selector = NSSelectorFromString("completeTaskWithError:retryable:")

        private let method: Method

        /// Returns `nil` if `NWURLSessionTask` is unavailable or if the selector is absent.
        static func build() -> NWTaskCompleteRetryable? {
            guard let klass = NSClassFromString("NWURLSessionTask") else {
                return nil
            }
            return try? NWTaskCompleteRetryable(selector: self.selector, klass: klass)
        }

        private init(selector: Selector, klass: AnyClass) throws {
            self.method = try dd_class_getInstanceMethod(klass, selector)
            super.init()
        }

        func swizzle(intercept: @escaping (URLSessionTask, Error?) -> Void) {
            typealias Signature = @convention(block) (URLSessionTask, Error?, Bool) -> Void
            swizzle(method) { previousImplementation -> Signature in
                return { task, error, retryable in
                    previousImplementation(task, Self.selector, error, retryable)
                    intercept(task, error)
                }
            }
        }
    }

    /// Swizzles `NWURLSession._dataTaskWithURL:delegate:` to inject `NWDelegatelessTaskProxy`
    /// when `delegate == nil`, capturing HTTP success for delegate-less NW tasks (iOS 18.4+).
    ///
    /// On the NW stack, `setState:` and `completeTaskWithError:` don't fire for HTTP 200 on
    /// delegate-less tasks. By injecting a proxy as the session delegate, NWURLSession calls
    /// `URLSession:task:didCompleteWithError:` on it at HTTP success.
    /// The proxy is retained via an associated object on the task to survive NWURLSession's
    /// weak delegate reference.
    class NWDelegatelessURLCompletion: MethodSwizzler<
        @convention(c) (URLSession, Selector, URL, AnyObject?) -> URLSessionDataTask,
        @convention(block) (URLSession, URL, AnyObject?) -> URLSessionDataTask
    > {
        private static let selector = NSSelectorFromString("_dataTaskWithURL:delegate:")
        private let method: Method

        static func build() -> NWDelegatelessURLCompletion? {
            guard let klass = NSClassFromString("NWURLSession") else { return nil }
            return try? NWDelegatelessURLCompletion(selector: self.selector, klass: klass)
        }

        private init(selector: Selector, klass: AnyClass) throws {
            self.method = try dd_class_getInstanceMethod(klass, selector)
            super.init()
        }

        func swizzle(interceptSetState: @escaping (URLSessionTask, Int) -> Void) {
            typealias Signature = @convention(block) (URLSession, URL, AnyObject?) -> URLSessionDataTask
            swizzle(method) { previousImplementation -> Signature in
                return { session, url, delegate in
                    guard delegate == nil else {
                        return previousImplementation(session, Self.selector, url, delegate)
                    }
                    let proxy = NWDelegatelessTaskProxy { task in
                        interceptSetState(task, URLSessionTask.State.completed.rawValue)
                    }
                    let task = previousImplementation(session, Self.selector, url, proxy)
                    objc_setAssociatedObject(task, &nwDelegatelessProxyKey, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                    return task
                }
            }
        }
    }

    /// Swizzles `NWURLSession._dataTaskWithRequest:delegate:` to inject `NWDelegatelessTaskProxy`
    /// when `delegate == nil`. Mirrors `NWDelegatelessURLCompletion` for `URLRequest`-based tasks.
    class NWDelegatelessRequestCompletion: MethodSwizzler<
        @convention(c) (URLSession, Selector, URLRequest, AnyObject?) -> URLSessionDataTask,
        @convention(block) (URLSession, URLRequest, AnyObject?) -> URLSessionDataTask
    > {
        private static let selector = NSSelectorFromString("_dataTaskWithRequest:delegate:")
        private let method: Method

        static func build() -> NWDelegatelessRequestCompletion? {
            guard let klass = NSClassFromString("NWURLSession") else { return nil }
            return try? NWDelegatelessRequestCompletion(selector: self.selector, klass: klass)
        }

        private init(selector: Selector, klass: AnyClass) throws {
            self.method = try dd_class_getInstanceMethod(klass, selector)
            super.init()
        }

        func swizzle(interceptSetState: @escaping (URLSessionTask, Int) -> Void) {
            typealias Signature = @convention(block) (URLSession, URLRequest, AnyObject?) -> URLSessionDataTask
            swizzle(method) { previousImplementation -> Signature in
                return { session, request, delegate in
                    guard delegate == nil else {
                        return previousImplementation(session, Self.selector, request, delegate)
                    }
                    let proxy = NWDelegatelessTaskProxy { task in
                        interceptSetState(task, URLSessionTask.State.completed.rawValue)
                    }
                    let task = previousImplementation(session, Self.selector, request, proxy)
                    objc_setAssociatedObject(task, &nwDelegatelessProxyKey, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                    return task
                }
            }
        }
    }
}

// MARK: - NWDelegatelessTaskProxy

/// Synthetic session delegate injected into delegate-less NW tasks to capture HTTP success.
///
/// NWURLSession holds only a weak reference to the session delegate, so this proxy is kept
/// alive by being attached as an associated object on the task via `nwDelegatelessProxyKey`.
private class NWDelegatelessTaskProxy: NSObject {
    private let onComplete: (URLSessionTask) -> Void

    init(onComplete: @escaping (URLSessionTask) -> Void) {
        self.onComplete = onComplete
    }

    @objc(URLSession:task:didCompleteWithError:)
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        onComplete(task)
    }
}

private var nwDelegatelessProxyKey: UInt8 = 0
