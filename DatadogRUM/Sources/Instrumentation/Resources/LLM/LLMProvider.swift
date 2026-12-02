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

extension LLMProvider {
    /// The model the app asked for: `model` in the JSON body (OpenAI, Anthropic), or the URL path (Gemini).
    func requestedModel(url: URL?, body: Data?) -> String? {
        switch self {
        case .openai, .anthropic:
            guard let body, let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                return nil
            }
            return json["model"] as? String
        case .google:
            // e.g. `/v1beta/models/gemini-flash-lite-latest:streamGenerateContent`
            let components = url?.path.split(separator: "/") ?? []
            guard let index = components.firstIndex(of: "models"), index + 1 < components.count else {
                return nil
            }
            return components[index + 1].split(separator: ":").first.map(String.init)
        }
    }

    /// Whether the request carries a provider credential, meaning the app ships an API key or token.
    /// Only checks that a credential is present. Its value is never read or recorded.
    static func hasClientSideKey(in request: URLRequest) -> Bool {
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
        if authorization.lowercased().hasPrefix("bearer "), authorization.count > "bearer ".count {
            return true
        }
        for header in ["x-api-key", "x-goog-api-key"] where request.value(forHTTPHeaderField: header)?.isEmpty == false {
            return true
        }
        let queryItems = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return queryItems.contains { $0.name == "key" && $0.value?.isEmpty == false }
    }

    /// Time the provider reports spending on the request, in seconds: `openai-processing-ms`,
    /// or the first `dur=` (milliseconds) of `server-timing` (Gemini, Anthropic).
    static func providerProcessingTime(in response: HTTPURLResponse) -> TimeInterval? {
        if let milliseconds = response.value(forHTTPHeaderField: "openai-processing-ms").flatMap(Double.init) {
            return milliseconds / 1_000
        }
        guard let serverTiming = response.value(forHTTPHeaderField: "server-timing"),
              let range = serverTiming.range(of: #"dur=[0-9]+(\.[0-9]+)?"#, options: .regularExpression),
              let milliseconds = Double(serverTiming[range].dropFirst("dur=".count)) else {
            return nil
        }
        return milliseconds / 1_000
    }
}

/// Estimated cost of an LLM request from a small, hardcoded price table (POC only: prices change).
///
/// Cached-input discounts, batch and priority tiers are ignored, so this is the standard rate.
internal enum LLMPricing {
    /// US dollars per 1M tokens, as (input, output). Prices checked on 02-12-2026.
    private static let pricesPerMillionTokens: [String: (input: Double, output: Double)] = [
        "gpt-4o-mini": (0.15, 0.60),
        "claude-opus-5-5": (4.00, 20.00),
        "gemini-3.5-flash-lite": (0.30, 2.50),
    ]

    /// Returns the estimated cost in US dollars, or `nil` for an unknown model or missing token counts.
    /// Dated model versions (e.g. `gpt-4o-mini-2024-07-18`) use the price of the longest matching model name.
    static func estimatedCost(modelName: String?, inputTokens: Int?, outputTokens: Int?) -> Double? {
        guard let modelName = modelName?.lowercased(), let inputTokens, let outputTokens else {
            return nil
        }
        guard let price = pricesPerMillionTokens
            .filter({ modelName.hasPrefix($0.key) })
            .max(by: { $0.key.count < $1.key.count })?
            .value else {
            return nil
        }
        return (Double(inputTokens) * price.input + Double(outputTokens) * price.output) / 1_000_000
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
    /// The model the app asked for, to compare with `modelName` (the model that answered).
    static let requestedModel = "llm.requested_model"
    /// Why the model stopped, as reported by the provider (lowercased), e.g. `stop`, `end_turn`, `max_tokens`, `tool_calls`.
    static let finishReason = "llm.finish_reason"
    /// Whether the request carries a provider credential, meaning the app ships an API key or token.
    static let clientSideKey = "llm.client_side_key"
    /// Seconds the provider reports spending on the request, to compare with the network timings.
    static let providerProcessingTime = "llm.provider_processing_time"
    /// Longest time in seconds between two network chunks of a streamed response. This is the network side:
    /// it says nothing about when text appears on screen.
    static let longestNetworkGap = "llm.longest_network_gap"
    /// Seconds per output token while streaming: (last chunk - first chunk) / output tokens.
    static let timePerOutputToken = "llm.time_per_output_token"
    static let inputTokens = "llm.input_tokens"
    static let outputTokens = "llm.output_tokens"
    static let totalTokens = "llm.total_tokens"
    /// Estimated cost in US dollars, from input and output tokens and a hardcoded price table.
    static let estimatedCost = "llm.estimated_cost"
    /// Seconds between the request start and the first chunk of a streamed response body.
    static let timeToFirstToken = "llm.time_to_first_token"
}
