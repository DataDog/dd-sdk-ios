/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Model and token usage read from an LLM provider response.
internal struct LLMUsage: Equatable {
    var modelName: String?
    var inputTokens: Int?
    var outputTokens: Int?
    var totalTokens: Int?
    var finishReason: String?
}

/// Reads `LLMUsage` from LLM provider response bodies.
///
/// Supports JSON bodies and Server-Sent Events (streamed) bodies. In streams, usage usually arrives in the
/// last events, so values from later events replace earlier ones. Prompt and completion text are never read.
internal enum LLMResponseParser {
    static func parse(data: Data, mimeType: String?, provider: LLMProvider) -> LLMUsage? {
        let mimeType = mimeType?.lowercased() ?? ""
        let payloads: [Data]
        if mimeType.contains("text/event-stream") {
            payloads = serverSentEventPayloads(in: data)
        } else if mimeType.contains("json") {
            payloads = [data]
        } else {
            return nil
        }

        var usage = LLMUsage()
        for payload in payloads {
            guard let event = try? decoder.decode(LLMResponsePayload.self, from: payload) else {
                continue
            }
            usage.merge(event.llmUsage(for: provider))
        }

        // Anthropic doesn't report a total, so it is computed from input and output tokens.
        if usage.totalTokens == nil, let inputTokens = usage.inputTokens, let outputTokens = usage.outputTokens {
            usage.totalTokens = inputTokens + outputTokens
        }
        usage.finishReason = usage.finishReason?.lowercased()
        return usage == LLMUsage() ? nil : usage
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    /// Returns the `data:` payloads of a Server-Sent Events body, without the `[DONE]` terminator.
    private static func serverSentEventPayloads(in data: Data) -> [Data] {
        let prefix = "data:"
        return String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .compactMap { line in
                guard line.hasPrefix(prefix) else {
                    return nil
                }
                let payload = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                return payload.isEmpty || payload == "[DONE]" ? nil : Data(payload.utf8)
            }
    }
}

private extension LLMUsage {
    /// Replaces values with the non-nil values of `other`.
    mutating func merge(_ other: LLMUsage) {
        modelName = other.modelName ?? modelName
        inputTokens = other.inputTokens ?? inputTokens
        outputTokens = other.outputTokens ?? outputTokens
        totalTokens = other.totalTokens ?? totalTokens
        finishReason = other.finishReason ?? finishReason
    }
}

// MARK: - Provider Response Models

/// Fields read from a JSON response or from one streamed event, for all supported providers.
/// Keys are decoded from snake case (`prompt_tokens` becomes `promptTokens`).
private struct LLMResponsePayload: Decodable {
    /// OpenAI and Anthropic model name.
    let model: String?
    /// OpenAI choices, read for `finish_reason`.
    let choices: [Choice]?
    /// Anthropic response stop reason.
    let stopReason: String?
    /// Anthropic streamed `message_delta` event, read for `stop_reason`.
    let delta: Delta?
    /// Gemini candidates, read for `finishReason`.
    let candidates: [Candidate]?
    /// OpenAI usage, Anthropic usage (also in the streamed `message_delta` event).
    let usage: Usage?
    /// Anthropic streamed `message_start` event.
    let message: Message?
    /// Gemini model name.
    let modelVersion: String?
    /// Gemini usage.
    let usageMetadata: UsageMetadata?

    struct Usage: Decodable {
        // OpenAI
        let promptTokens: Int?
        let completionTokens: Int?
        let totalTokens: Int?
        // Anthropic
        let inputTokens: Int?
        let outputTokens: Int?
    }

    struct Choice: Decodable {
        let finishReason: String?
    }

    struct Delta: Decodable {
        let stopReason: String?
    }

    struct Candidate: Decodable {
        let finishReason: String?
    }

    struct Message: Decodable {
        let model: String?
        let usage: Usage?
    }

    struct UsageMetadata: Decodable {
        let promptTokenCount: Int?
        let candidatesTokenCount: Int?
        let totalTokenCount: Int?
    }

    func llmUsage(for provider: LLMProvider) -> LLMUsage {
        switch provider {
        case .openai:
            return LLMUsage(
                modelName: model,
                inputTokens: usage?.promptTokens,
                outputTokens: usage?.completionTokens,
                totalTokens: usage?.totalTokens,
                finishReason: choices?.first?.finishReason
            )
        case .anthropic:
            var result = LLMUsage(
                modelName: message?.model,
                inputTokens: message?.usage?.inputTokens,
                outputTokens: message?.usage?.outputTokens
            )
            result.merge(LLMUsage(
                modelName: model,
                inputTokens: usage?.inputTokens,
                outputTokens: usage?.outputTokens,
                finishReason: stopReason ?? delta?.stopReason
            ))
            return result
        case .google:
            return LLMUsage(
                modelName: modelVersion,
                inputTokens: usageMetadata?.promptTokenCount,
                outputTokens: usageMetadata?.candidatesTokenCount,
                totalTokens: usageMetadata?.totalTokenCount,
                finishReason: candidates?.first?.finishReason
            )
        }
    }
}
