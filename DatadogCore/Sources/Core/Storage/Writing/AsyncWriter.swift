/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Writer performing writes asynchronously on a given queue.
internal struct AsyncWriter: SubmissionReportingWriter {
    private let writer: Writer
    private let queue: DispatchQueue
    /// Keeps sudden termination disabled until the write completes, including writes made after the event
    /// write context returned.
    private let suddenTermination: SuddenTerminationControl

    init(
        execute otherWriter: Writer,
        on queue: DispatchQueue,
        suddenTermination: SuddenTerminationControl = ProcessSuddenTerminationControl()
    ) {
        self.writer = otherWriter
        self.queue = queue
        self.suddenTermination = suddenTermination
    }

    func submit<T: Encodable>(value: T) -> Bool {
        write(value: value)
        return true
    }

    func write<T: Encodable, M: Encodable>(value: T, metadata: M?, completion: @escaping CompletionHandler) {
        suddenTermination.async(on: queue) { writer.write(value: value, metadata: metadata, completion: completion) }
    }
}

internal struct NOPWriter: Writer {
    func write<T: Encodable, M: Encodable>(value: T, metadata: M?, completion: @escaping CompletionHandler) {
        completion()
    }
}
