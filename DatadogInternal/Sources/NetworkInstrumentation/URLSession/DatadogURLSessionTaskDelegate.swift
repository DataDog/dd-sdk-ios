/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// The task delegate the SDK attaches to each `URLSessionTask` to collect detailed timings
/// (see `URLSessionInstrumentation.trackDetailedTimings`).
///
/// A task delegate receives messages before the session delegate, and the session delegate still receives the
/// messages the task delegate doesn't implement. This delegate:
/// - records the task metrics and response data, then forwards both calls to the delegate that would otherwise
///   receive them: the task's previous delegate or, if it doesn't implement them, the session delegate;
/// - forwards every other call to the task's previous delegate through Objective-C message forwarding. Calls that
///   neither implements still go to the session delegate.
///
/// Calls are forwarded by selector rather than through protocol casts, as proxy delegates (e.g. RxCocoa's) implement
/// methods through message forwarding and fail `as?` casts.
///
/// The task strongly references its delegate until it completes, and this delegate strongly references the previous
/// task delegate, as the task did before.
internal final class DatadogURLSessionTaskDelegate: NSObject, URLSessionTaskDelegate, URLSessionDataDelegate {
    /// The task delegate replaced by this delegate, if any.
    let previousDelegate: URLSessionTaskDelegate?
    /// The feature to notify. Weak, so the task does not retain the feature.
    private weak var feature: NetworkInstrumentationFeature?
    /// The task this delegate is attached to. Weak, as the task retains its delegate.
    private weak var task: URLSessionTask?
    /// Whether the task metrics were received.
    private var didReceiveMetrics = false
    /// Threads currently checking if `previousDelegate` responds to a selector, to break circular forwarding chains.
    @ReadWriteLock
    private var respondingThreads: Set<pthread_t> = []

    init(previousDelegate: URLSessionTaskDelegate?, task: URLSessionTask, feature: NetworkInstrumentationFeature) {
        self.previousDelegate = previousDelegate
        self.task = task
        self.feature = feature
        super.init()
    }

    deinit {
        // The task releases its delegate once it completes, after delivering the metrics. Being released without
        // metrics means the delegate was replaced by one that doesn't forward them, so they will never arrive.
        if !didReceiveMetrics, let task = task {
            feature?.taskWillNotCollectMetrics(task)
        }
    }

    // MARK: - URLSessionTaskDelegate

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        didReceiveMetrics = true
        feature?.task(task, didFinishCollecting: metrics)

        let selector = #selector(URLSessionTaskDelegate.urlSession(_:task:didFinishCollecting:))
        typealias Signature = @convention(c) (AnyObject, Selector, URLSession, URLSessionTask, URLSessionTaskMetrics) -> Void
        if let (receiver, implementation) = forwardingReceiver(of: selector, in: session) {
            unsafeBitCast(implementation, to: Signature.self)(receiver, selector, session, task, metrics)
        }
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        feature?.task(dataTask, didReceive: data)

        let selector = #selector(URLSessionDataDelegate.urlSession(_:dataTask:didReceive:) as (URLSessionDataDelegate) -> ((URLSession, URLSessionDataTask, Data) -> Void)?)
        typealias Signature = @convention(c) (AnyObject, Selector, URLSession, URLSessionDataTask, NSData) -> Void
        if let (receiver, implementation) = forwardingReceiver(of: selector, in: session) {
            unsafeBitCast(implementation, to: Signature.self)(receiver, selector, session, dataTask, data as NSData)
        }
    }

    // MARK: - Forwarding

    // swiftlint:disable:next implicitly_unwrapped_optional
    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) {
            return true
        }
        return previousDelegateResponds(to: aSelector)
    }

    // swiftlint:disable:next implicitly_unwrapped_optional
    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if previousDelegateResponds(to: aSelector) {
            return previousDelegate
        }
        return super.forwardingTarget(for: aSelector)
    }

    /// Returns `true` if the previous task delegate responds to the selector.
    ///
    /// If the previous delegate forwards back to this delegate (e.g. another proxy wrapping this one), a circular
    /// `responds(to:)` chain could form. A re-entrant call on the same thread returns `false` to break it.
    private func previousDelegateResponds(to selector: Selector) -> Bool {
        guard let previousDelegate = previousDelegate else {
            return false
        }

        let thread = pthread_self()
        var isReentrant = false
        _respondingThreads.mutate { isReentrant = !$0.insert(thread).inserted }
        guard !isReentrant else {
            return false
        }
        defer { _respondingThreads.mutate { _ = $0.remove(thread) } }

        return previousDelegate.responds(to: selector)
    }

    /// Returns the object that would receive the given message if this delegate did not implement it, and the
    /// implementation of the message in that object.
    ///
    /// - Parameters:
    ///   - selector: The message selector.
    ///   - session: The session of the task.
    /// - Returns: The previous task delegate if it responds to the selector, otherwise the session delegate if it
    ///   responds to it, otherwise `nil`.
    private func forwardingReceiver(of selector: Selector, in session: URLSession) -> (AnyObject, IMP)? {
        let receiver: AnyObject
        if previousDelegateResponds(to: selector), let previousDelegate = previousDelegate {
            receiver = previousDelegate
        } else if let sessionDelegate = session.delegate, sessionDelegate.responds(to: selector) {
            receiver = sessionDelegate
        } else {
            return nil
        }

        // For a receiver implementing the message through forwarding (e.g. an `NSProxy`), this returns the runtime's
        // forwarding implementation, which triggers the same forwarding as a regular message send.
        guard let receiverClass = object_getClass(receiver),
              let implementation = class_getMethodImplementation(receiverClass, selector) else {
            return nil
        }
        return (receiver, implementation)
    }
}
