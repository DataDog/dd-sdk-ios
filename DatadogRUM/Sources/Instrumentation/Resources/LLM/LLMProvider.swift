/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// An LLM provider whose API is called directly from the app.
///
/// The provider is detected from the exact request host, so proxies and self-hosted gateways are not detected.
internal enum LLMProvider: String {
    case openai
    case anthropic
    case google

    init?(url: URL?) {
        switch url?.host?.lowercased() {
        case "api.openai.com":
            self = .openai
        case "api.anthropic.com":
            self = .anthropic
        case "generativelanguage.googleapis.com":
            self = .google
        default:
            return nil
        }
    }
}

/// POC switch for LLM request tracking. Not exposed in the public configuration.
internal enum LLMTracking {
    static let isEnabled = true
}

/// RUM resource attributes added to LLM requests. The names match LLM Observability span fields.
internal enum LLMAttributes {
    static let modelProvider = "llm.model_provider"
    static let modelName = "llm.model_name"
    static let inputTokens = "llm.input_tokens"
    static let outputTokens = "llm.output_tokens"
    static let totalTokens = "llm.total_tokens"
    /// Seconds between the request start and the first chunk of a streamed response body.
    static let timeToFirstToken = "llm.time_to_first_token"
}
