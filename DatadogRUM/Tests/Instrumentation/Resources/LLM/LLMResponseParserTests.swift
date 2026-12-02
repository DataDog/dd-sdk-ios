/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogRUM

class LLMResponseParserTests: XCTestCase {
    // MARK: - Provider Detection

    func testItDetectsProviderFromRequestHost() {
        XCTAssertEqual(LLMProvider(url: URL(string: "https://api.openai.com/v1/chat/completions")), .openai)
        XCTAssertEqual(LLMProvider(url: URL(string: "https://API.ANTHROPIC.COM/v1/messages")), .anthropic)
        XCTAssertEqual(
            LLMProvider(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent")),
            .google
        )
        XCTAssertNil(LLMProvider(url: URL(string: "https://api.shopist.io/products")))
        XCTAssertNil(LLMProvider(url: URL(string: "https://openai.com.evil.example/v1/chat/completions")))
        XCTAssertNil(LLMProvider(url: nil))
    }

    // MARK: - OpenAI

    func testItParsesOpenAIResponses() {
        let json = """
        {
            "id": "chatcmpl-1",
            "model": "gpt-4o-mini-2024-07-18",
            "choices": [{"message": {"role": "assistant", "content": "Hi"}, "finish_reason": "stop"}],
            "usage": {"prompt_tokens": 12, "completion_tokens": 3, "total_tokens": 15}
        }
        """
        let stream = """
        data: {"model":"gpt-4o-mini-2024-07-18","choices":[{"delta":{"content":"Hello"}}],"usage":null}

        data: {"model":"gpt-4o-mini-2024-07-18","choices":[{"delta":{"content":" there"},"finish_reason":"stop"}],"usage":null}

        data: {"model":"gpt-4o-mini-2024-07-18","choices":[],"usage":{"prompt_tokens":12,"completion_tokens":3,"total_tokens":15}}

        data: [DONE]

        """
        let expected = LLMUsage(modelName: "gpt-4o-mini-2024-07-18", inputTokens: 12, outputTokens: 3, totalTokens: 15, finishReason: "stop")

        XCTAssertEqual(parse(json, mimeType: "application/json", provider: .openai), expected)
        XCTAssertEqual(parse(stream, mimeType: "text/event-stream", provider: .openai), expected)
    }

    // MARK: - Anthropic

    func testItParsesAnthropicResponses() {
        let json = """
        {
            "id": "msg_1",
            "type": "message",
            "model": "claude-haiku-4-5",
            "content": [{"type": "text", "text": "Hi"}],
            "stop_reason": "end_turn",
            "usage": {"input_tokens": 20, "output_tokens": 7}
        }
        """
        // In streams, `message_start` carries the input tokens and `message_delta` the final output tokens.
        let stream = """
        event: message_start\r
        data: {"type":"message_start","message":{"id":"msg_1","model":"claude-haiku-4-5","usage":{"input_tokens":20,"output_tokens":1}}}\r
        \r
        event: content_block_delta\r
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}\r
        \r
        event: message_delta\r
        data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":7}}\r
        \r
        event: message_stop\r
        data: {"type":"message_stop"}\r
        \r

        """
        let expected = LLMUsage(modelName: "claude-haiku-4-5", inputTokens: 20, outputTokens: 7, totalTokens: 27, finishReason: "end_turn")

        XCTAssertEqual(parse(json, mimeType: "application/json", provider: .anthropic), expected)
        XCTAssertEqual(parse(stream, mimeType: "text/event-stream; charset=utf-8", provider: .anthropic), expected)
    }

    // MARK: - Gemini

    func testItParsesGeminiResponses() {
        let json = """
        {
            "candidates": [{"content": {"parts": [{"text": "Hi"}]}, "finishReason": "STOP"}],
            "usageMetadata": {"promptTokenCount": 8, "candidatesTokenCount": 4, "totalTokenCount": 12},
            "modelVersion": "gemini-2.5-flash"
        }
        """
        let stream = """
        data: {"candidates":[{"content":{"parts":[{"text":"H"}]}}],"usageMetadata":{"promptTokenCount":8,"totalTokenCount":8},"modelVersion":"gemini-2.5-flash"}

        data: {"candidates":[{"content":{"parts":[{"text":"i"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":8,"candidatesTokenCount":4,"totalTokenCount":12},"modelVersion":"gemini-2.5-flash"}

        """
        let expected = LLMUsage(modelName: "gemini-2.5-flash", inputTokens: 8, outputTokens: 4, totalTokens: 12, finishReason: "stop")

        XCTAssertEqual(parse(json, mimeType: "application/json", provider: .google), expected)
        XCTAssertEqual(parse(stream, mimeType: "text/event-stream", provider: .google), expected)
    }

    // MARK: - Estimated Cost

    func testItEstimatesCostFromModelPrices() {
        // Dated model versions match the longest known prefix.
        XCTAssertEqual(try XCTUnwrap(LLMPricing.estimatedCost(modelName: "gpt-4o-mini-2024-07-18", inputTokens: 1_000_000, outputTokens: 1_000_000)), 0.75, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(LLMPricing.estimatedCost(modelName: "claude-opus-5-5", inputTokens: 1_000, outputTokens: 1_000)), 0.024, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(LLMPricing.estimatedCost(modelName: "gemini-3.5-flash-lite", inputTokens: 1_000_000, outputTokens: 1_000_000)), 2.8, accuracy: 1e-9)
        XCTAssertNil(LLMPricing.estimatedCost(modelName: "some-unknown-model", inputTokens: 10, outputTokens: 10), "No price, no cost")
        XCTAssertNil(LLMPricing.estimatedCost(modelName: "gpt-4o-mini", inputTokens: 10, outputTokens: nil), "Both token counts are needed")
        XCTAssertNil(LLMPricing.estimatedCost(modelName: nil, inputTokens: 10, outputTokens: 10))
    }

    // MARK: - Unusable Bodies

    func testItReturnsNilWhenBodyHasNoLLMData() {
        let openAIBody = #"{"model":"gpt-4o-mini","usage":{"prompt_tokens":1,"completion_tokens":1,"total_tokens":2}}"#

        XCTAssertNil(parse(openAIBody, mimeType: "text/html", provider: .openai), "Only JSON and SSE bodies are parsed")
        XCTAssertNil(parse(openAIBody, mimeType: nil, provider: .openai))
        XCTAssertNil(parse("{ not json", mimeType: "application/json", provider: .openai))
        XCTAssertNil(
            parse(#"{"error":{"type":"invalid_request_error","message":"Incorrect API key"}}"#, mimeType: "application/json", provider: .openai),
            "Error responses have no model or usage"
        )
        XCTAssertNil(parse("data: [DONE]\n\n", mimeType: "text/event-stream", provider: .openai))
    }

    // MARK: - Helpers

    private func parse(_ body: String, mimeType: String?, provider: LLMProvider) -> LLMUsage? {
        LLMResponseParser.parse(data: Data(body.utf8), mimeType: mimeType, provider: provider)
    }
}
