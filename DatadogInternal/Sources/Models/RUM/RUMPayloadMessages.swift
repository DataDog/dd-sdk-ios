/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Defines types that are sent by RUM on the message-bus.
public enum RUMPayloadMessages {
    /// Message to send when RUM view is reset.
    public static let viewReset = "rum-view-reset"
    /// Message to send when the RUM session is stopped with `stopSession()`. It resets the RUM view, and a crash is not
    /// reported until a new view is tracked.
    public static let sessionStop = "rum-session-stop"
}

/// The active RUM view event, sent by RUM on the message-bus.
///
/// `DatadogInternal` does not define the RUM event models (they are in `DatadogRUM`), so the view event is type-erased.
/// Modules that do not depend on `DatadogRUM` (for example Crash Reporting) can store and encode it, but not read it.
public struct RUMViewEventPayload {
    /// The type-erased RUM view event.
    public let viewEvent: AnyCodable

    public init<Event: Encodable>(_ viewEvent: Event) {
        self.viewEvent = AnyCodable(viewEvent)
    }
}

extension AnyCodable {
    /// Decodes a concrete type from a type-erased value.
    ///
    /// The value can hold the concrete type itself, or a JSON tree decoded from a persisted context.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if let value = value as? T {
            return value
        }
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// Lightweight representation of current RUM session state, used to compute `RUMOffViewEventsHandlingRule`.
/// It gets serialized into fatal error context for computing the rule upon app process restart.
public struct RUMSessionState: Codable, Equatable {
    /// The session ID.
    public let sessionUUID: UUID
    /// `true` is the session is sampled.
    public let isSampled: Bool
    /// If this is the very first session in the app process (`true`) or was re-created upon timeout (`false`).
    public let isInitialSession: Bool
    /// If this session has ever tracked any view (used to reason about "application launch" events).
    public let hasTrackedAnyView: Bool
    /// If there was a Session Replay recording pending at the moment of starting this session (`nil` if SR Feature was not configured).
    public let didStartWithReplay: Bool?
    /// If the timeseries collector has collected data for this session. Starts `false` and is refreshed by the session
    /// once the first sample is collected, so a crash reported in the next process can still tell.
    public let hasTimeseries: Bool

    /// Creates a RUM Session State
    /// - Parameters:
    ///   - sessionUUID: The session ID.
    ///   - isSampled: `true` is the session is sampled.
    ///   - isInitialSession: If this is the very first session in the app process (`true`) or was re-created upon timeout (`false`).
    ///   - hasTrackedAnyView: If this session has ever tracked any view (used to reason about "application launch" events).
    ///   - didStartWithReplay: If there was a Session Replay recording pending at the moment of starting this session (`nil` if SR Feature was not configured).
    ///   - hasTimeseries: If the timeseries collector has collected data for this session.
    public init(
        sessionUUID: UUID,
        isSampled: Bool,
        isInitialSession: Bool,
        hasTrackedAnyView: Bool,
        didStartWithReplay: Bool?,
        hasTimeseries: Bool = false
    ) {
        self.sessionUUID = sessionUUID
        self.isSampled = isSampled
        self.isInitialSession = isInitialSession
        self.hasTrackedAnyView = hasTrackedAnyView
        self.didStartWithReplay = didStartWithReplay
        self.hasTimeseries = hasTimeseries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionUUID = try container.decode(UUID.self, forKey: .sessionUUID)
        isInitialSession = try container.decode(Bool.self, forKey: .isInitialSession)
        hasTrackedAnyView = try container.decode(Bool.self, forKey: .hasTrackedAnyView)
        didStartWithReplay = try container.decodeIfPresent(Bool.self, forKey: .didStartWithReplay)
        // `isSampled` was introduced in a later SDK version. For crash reports persisted by older
        // SDK versions, fall back to deriving the sampling state from `sessionUUID`: a null UUID
        // indicated a rejected (non-sampled) session in the previous encoding.
        isSampled = try container.decodeIfPresent(Bool.self, forKey: .isSampled) ?? (sessionUUID != UUID.dd.nullUUID)
        hasTimeseries = try container.decodeIfPresent(Bool.self, forKey: .hasTimeseries) ?? false
    }
}

/// Error message consumed by RUM on the message-bus.
public struct RUMErrorMessage {
    /// The time of the error
    public let time: Date
    /// The RUM error message
    public let message: String
    /// The RUM error source
    public let source: String
    /// The RUM error type
    public let type: String?
    /// The RUM error stack
    public let stack: String?
    /// The RUM attributes
    public let attributes: [String: Encodable]
    /// Binary images if need to decode the stack trace
    public let binaryImages: [BinaryImage]?

    /// Create a Log error message to be sent on the message-bus.
    /// 
    /// - Parameters:
    ///   - time: The time of the error
    ///   - message: The RUM error message
    ///   - source: The RUM error source
    ///   - type: The RUM error type
    ///   - stack: The RUM error stack
    ///   - attributes: The RUM attributes
    ///   - binaryImages: Binary images if need to decode the stack trace
    public init(
        time: Date,
        message: String,
        source: String,
        type: String?,
        stack: String?,
        attributes: [String: Encodable],
        binaryImages: [BinaryImage]?
    ) {
        self.time = time
        self.message = message
        self.source = source
        self.type = type
        self.stack = stack
        self.attributes = attributes
        self.binaryImages = binaryImages
    }
}

/// Flag evaluation message consumed by RUM on the message-bus.
public struct RUMFlagEvaluationMessage {
    /// The flag key
    public let flagKey: String
    /// The evaluated value
    public let value: any Encodable

    /// Create a flag evaluation message to be sent on the message-bus.
    ///
    /// - Parameters:
    ///   - flagKey: The flag key
    ///   - value: The evaluated value
    public init(flagKey: String, value: any Encodable) {
        self.flagKey = flagKey
        self.value = value
    }
}
