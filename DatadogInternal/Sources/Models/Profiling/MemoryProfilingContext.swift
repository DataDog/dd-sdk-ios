/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

/// The memory profiling sampling decision for the current RUM session.
public struct MemoryProfilingContext: AdditionalContext {
    public static let key = "memory-profiling"

    public let isSampled: Bool

    public init(isSampled: Bool) {
        self.isSampled = isSampled
    }
}
