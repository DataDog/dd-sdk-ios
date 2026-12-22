/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/* Collection of mappings from various types to `RUMDataModel` format. */

extension BinaryInteger {
    var toInt64: Int64 {
        return Int64(clamping: self)
    }
}

internal extension RUMUUID {
    var toRUMDataFormat: String {
        return rawValue.uuidString.lowercased()
    }
}

internal extension RUMInternalErrorSource {
    var toRUMDataFormat: RUMErrorEvent.Error.Source {
        switch self {
        case .custom: return .custom
        case .source: return .source
        case .network: return .network
        case .webview: return .webview
        case .console: return .console
        case .logger: return .logger
        }
    }
}

internal extension RUMActionType {
    var toRUMDataFormat: RUMActionEvent.Action.ActionType {
        switch self {
        case .tap: return .tap
        case .click: return .click
        case .scroll: return .scroll
        case .swipe: return .swipe
        case .custom: return .custom
        }
    }
}

internal extension RUMViewEvent.Source {
    var toErrorEventSource: RUMErrorEvent.Source {
        switch self {
        case .ios: return .ios
        case .android: return .android
        case .browser: return .browser
        case .reactNative: return .reactNative
        case .flutter: return .flutter
        case .roku: return .roku
        case .unity: return .unity
        case .kotlinMultiplatform: return .kotlinMultiplatform
        case .electron: return .electron
        case .cpp: return .cpp
        case .maui: return .maui
        case .unreal: return .unreal
        }
    }
}

internal extension RUMViewEvent {
    /// Metadata associated with the `RUMViewEvent`.
    /// It may be used to filter out the `RUMViewEvent` from the batch.
    struct Metadata: Codable {
        let id: String
        let documentVersion: Int64
        let hasAccessibility: Bool?
        /// Duration of the view in nanoseconds.
        let duration: Int64?
        /// Index of the view within its session (0 for the first view).
        let indexInSession: Int?
        /// `true` when this full event is a delta baseline under the `viewUpdates` feature flag — i.e. it is
        /// followed by `RUMViewUpdateEvent` deltas computed against it. A baseline is only redundant once a
        /// newer full event of the same view is kept in the same batch: `RUMViewEventsFilter` then drops it
        /// together with its dependent deltas.
        let isDeltaBaseline: Bool?
        /// `true` when this metadata describes a `RUMViewUpdateEvent` delta rather than a full `RUMViewEvent`.
        /// Optional so that metadata written by earlier SDK versions keeps decoding.
        let isViewUpdate: Bool?

        private enum CodingKeys: String, CodingKey {
            case id = "id"
            case documentVersion = "document_version"
            case hasAccessibility = "has_accessibility"
            case duration = "duration"
            case indexInSession = "index"
            case isDeltaBaseline = "is_delta_baseline"
            case isViewUpdate = "is_view_update"
        }

        init(
            id: String,
            documentVersion: Int64,
            hasAccessibility: Bool? = false,
            duration: Int64? = nil,
            indexInSession: Int? = nil,
            isDeltaBaseline: Bool? = false,
            isViewUpdate: Bool? = nil
        ) {
            self.id = id
            self.documentVersion = documentVersion
            self.hasAccessibility = hasAccessibility
            self.duration = duration
            self.indexInSession = indexInSession
            self.isDeltaBaseline = isDeltaBaseline
            self.isViewUpdate = isViewUpdate
        }
    }

    enum EventType: String, Codable {
        case view
    }

    /// Creates `Metadata` from the given `RUMViewEvent`.
    /// - Returns: The `Metadata` for the given `RUMViewEvent`.
    func metadata(viewIndexInSession: Int, isDeltaBaseline: Bool = false) -> Metadata {
        return Metadata(
            id: view.id,
            documentVersion: dd.documentVersion,
            hasAccessibility: view.accessibility != nil,
            duration: view.timeSpent,
            indexInSession: viewIndexInSession,
            isDeltaBaseline: isDeltaBaseline
        )
    }
}

internal extension RUMViewUpdateEvent {
    /// Creates `RUMViewEvent.Metadata` from the given `RUMViewUpdateEvent`.
    /// It lets `RUMViewEventsFilter` drop deltas superseded by a newer full event of the same view.
    /// - Returns: The `Metadata` for the given `RUMViewUpdateEvent`.
    func metadata() -> RUMViewEvent.Metadata {
        return RUMViewEvent.Metadata(
            id: view.id,
            documentVersion: dd.documentVersion,
            hasAccessibility: view.accessibility != nil,
            isDeltaBaseline: nil,
            isViewUpdate: true
        )
    }
}

internal extension DDThread {
    var toRUMDataFormat: RUMErrorEvent.Error.Threads {
        return .init(
            crashed: crashed,
            name: name,
            stack: stack,
            state: nil
        )
    }
}

internal extension Array where Element == DDThread {
    var toRUMDataFormat: [RUMErrorEvent.Error.Threads] { map { $0.toRUMDataFormat } }
}

internal extension BinaryImage {
    var toRUMDataFormat: RUMErrorEvent.Error.BinaryImages {
        return .init(
            arch: architecture,
            isSystem: isSystemLibrary,
            loadAddress: loadAddress,
            maxAddress: maxAddress,
            name: libraryName,
            uuid: uuid
        )
    }
}

internal extension Array where Element == BinaryImage {
    var toRUMDataFormat: [RUMErrorEvent.Error.BinaryImages] { map { $0.toRUMDataFormat } }
}

internal extension DDCrashReport.Meta {
    var toRUMDataFormat: RUMErrorEvent.Error.Meta {
        return .init(
            codeType: codeType,
            exceptionCodes: exceptionCodes,
            exceptionType: exceptionType,
            incidentIdentifier: incidentIdentifier,
            parentProcess: parentProcess,
            path: path,
            process: process
        )
    }
}

// MARK: - Mappings from RUM-free types in DatadogInternal

extension Vital.StepType {
    /// Maps the RUM vital step type to the RUM-free step type that other modules read.
    init(_ stepType: RUMVitalOperationStepEvent.Vital.StepType) {
        switch stepType {
        case .start: self = .start
        case .update: self = .update
        case .retry: self = .retry
        case .end: self = .end
        }
    }
}

extension TelemetryUsageEvent.Telemetry.Usage.TelemetryCommonFeaturesUsage.AddOperationStepVital.ActionType {
    /// Maps the RUM-free telemetry action type to the RUM telemetry model.
    init(_ actionType: UsageTelemetry.Event.OperationStepVital.ActionType) {
        switch actionType {
        case .start: self = .start
        case .succeed: self = .succeed
        case .fail: self = .fail
        }
    }
}
