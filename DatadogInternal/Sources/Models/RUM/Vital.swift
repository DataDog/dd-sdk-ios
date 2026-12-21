/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

public struct Vital: Encodable, Equatable {
    /// Step type of a feature operation vital. The raw values match `RUMVitalOperationStepEvent.Vital.StepType`.
    public enum StepType: String, Equatable {
        case start
        case update
        case retry
        case end
    }

    enum CodingKeys: String, CodingKey {
        case id
        case type
        case name
        case start = "start_ns"
        case duration = "duration_ns"
    }
    /// UUID of the vital
    public let id: String
    /// Type of the vital
    public let type: String = "vital"
    /// Name of the vital
    public let name: String
    /// Operation key of the vital
    public let operationKey: String?
    /// Step type of the vital ["start", "end"]
    public let operationStepType: StepType?
    /// Step type of the vital ["start", "end"]
    @available(*, deprecated, message: "Use `operationStepType`. The RUM vital model will move to DatadogRUM in the next major version.")
    public var stepType: RUMVitalOperationStepEvent.Vital.StepType? {
        operationStepType.flatMap { RUMVitalOperationStepEvent.Vital.StepType(rawValue: $0.rawValue) }
    }
    /// Date when the vital was created
    public let date: Date
    /// Interval between device and server time.
    public let serverTimeOffset: TimeInterval
    /// Duration of the vital in nanoseconds
    public var duration: Int64?
    /// Key identifier of the vital
    public let key: String

    public init(
        id: String,
        name: String,
        operationKey: String? = nil,
        operationStepType: StepType? = nil,
        date: Date = Date(),
        serverTimeOffset: TimeInterval = .zero,
        duration: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.operationKey = operationKey
        self.operationStepType = operationStepType
        self.date = date
        self.serverTimeOffset = serverTimeOffset
        self.duration = duration
        self.key = "\(name)-\(operationKey ?? "")"
    }

    @available(*, deprecated, message: "Use `init(id:name:operationKey:operationStepType:date:serverTimeOffset:duration:)`. The RUM vital model will move to DatadogRUM in the next major version.")
    public init(
        id: String,
        name: String,
        operationKey: String? = nil,
        stepType: RUMVitalOperationStepEvent.Vital.StepType?,
        date: Date = Date(),
        serverTimeOffset: TimeInterval = .zero,
        duration: Int64? = nil
    ) {
        self.init(
            id: id,
            name: name,
            operationKey: operationKey,
            operationStepType: stepType.flatMap { StepType(rawValue: $0.rawValue) },
            date: date,
            serverTimeOffset: serverTimeOffset,
            duration: duration
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(type, forKey: .type)
        try container.encode(name, forKey: .name)
        let start = date.addingTimeInterval(serverTimeOffset).timeIntervalSince1970.dd.toInt64Nanoseconds
        try container.encode(start, forKey: .start)
        try container.encodeIfPresent(duration, forKey: .duration)
    }
}
