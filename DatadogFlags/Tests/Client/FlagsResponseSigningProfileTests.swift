/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import CryptoKit

@_spi(Internal)
@testable import DatadogFlags

/// Conformance of the full response check of `FlagsResponseVerifier.verify` (the RFC 9421 verifier, the chain verifier
/// and the client state) with the shared corpus (`corpus.json` in ffe-system-test-data). Each case must give the
/// corpus verdict, reason and rule code. The rules that the corpus does not pin are in `FlagsResponseSigningTests`.
final class FlagsResponseSigningCorpusTests: XCTestCase {
    private struct Corpus: Decodable {
        let anchor_der_base64: String
        let cases: [Case]
    }

    private struct Message: Decodable {
        let method: String?
        let url: String?
        let status: Int?
        let headers: [[String]]
        let body_base64: String
    }

    private struct Case: Decodable {
        let id: String
        let now: TimeInterval
        let anchor_der_base64: String?
        let request: Message
        let response: Message
        let expected_accept: Bool
        let rejection_reason: String?
        let sdk_reason: String?
        let signature_base: String?
        let verified_response_headers: [String: String]?
        let rule_code_informative: Bool?
        let platform_dependent: Bool?
    }

    /// The SDK's own request copy. `URLRequest` joins repeated lines with ",".
    private func request(_ message: Message) throws -> URLRequest {
        var request = URLRequest(url: try XCTUnwrap(URL(string: XCTUnwrap(message.url))))
        request.httpMethod = message.method
        request.httpBody = try XCTUnwrap(Data(base64Encoded: message.body_base64))
        for header in message.headers {
            request.addValue(header[1], forHTTPHeaderField: header[0])
        }
        return request
    }

    /// `HTTPURLResponse` joins repeated lines with ", ", as `URLSession` does.
    private func response(_ message: Message, url: URL) throws -> HTTPURLResponse {
        var names: [String: String] = [:]
        var fields: [String: String] = [:]
        for header in message.headers {
            let name = names[header[0].lowercased(), default: header[0]]
            names[header[0].lowercased()] = name
            fields[name] = fields[name].map { $0 + ", " + header[1] } ?? header[1]
        }
        return try XCTUnwrap(HTTPURLResponse(url: url, statusCode: XCTUnwrap(message.status), httpVersion: "HTTP/1.1", headerFields: fields))
    }

    func testEveryResponseCaseOfThePinnedCorpus() throws {
        let differences = try runCorpus()
        XCTAssertEqual(differences, [:], differences.values.sorted().joined(separator: "\n"))
    }

    /// The case ID of each difference from the corpus, with a description.
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private func runCorpus() throws -> [String: String] {
        let data = try Data(contentsOf: SharedSigningFixtures.url("response-signing-v1", "corpus", "json"))
        let manifest = try JSONSerialization.jsonObject(
            with: Data(contentsOf: SharedSigningFixtures.url("response-signing-v1", "manifest", "json"))
        ) as? [String: Any]
        let entry = (manifest?["files"] as? [String: Any])?["corpus.json"] as? [String: Any]
        XCTAssertEqual(entry?["sha256"] as? String, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        XCTAssertEqual(corpus.cases.count, entry?["response_cases"] as? Int)
        XCTAssertEqual(corpus.cases.filter(\.expected_accept).count, entry?["accepted"] as? Int)

        var differences: [String: String] = [:]
        var acceptedCount = 0
        var rejected = 0
        for vector in corpus.cases {
            func differ(_ description: String) { differences[vector.id] = "\(vector.id): \(description)" }
            let anchor = try XCTUnwrap(Data(base64Encoded: vector.anchor_der_base64 ?? corpus.anchor_der_base64))
            let configuration = Flags.ResponseSigningConfiguration(mode: .required, trustedRootCertificates: [anchor])
            let verifier = FlagsResponseVerifier(configuration: configuration)
            let request = try request(vector.request)
            let response = try response(vector.response, url: try XCTUnwrap(request.url))
            let body = try XCTUnwrap(Data(base64Encoded: vector.response.body_base64))
            let now = Date(timeIntervalSince1970: vector.now)
            do {
                let verification = try verifier.verify(request: request, response: response, body: body, now: now)
                guard vector.expected_accept else {
                    differ("accepted, expected \(vector.sdk_reason ?? "") \(vector.rejection_reason ?? "")")
                    continue
                }
                acceptedCount += 1
                let proof = try FlagsResponseSignature.checkResponse(request: request, response: response, body: body, now: now)
                var verified: [String: String] = [:]
                for case let (name, value?) in verification.verifiedResponseHeaders {
                    verified[name] = value
                }
                if proof.signatureBase != vector.signature_base || verified != vector.verified_response_headers ?? [:] {
                    differ("the signature base or the verified headers differ")
                }
            } catch {
                guard !vector.expected_accept else {
                    differ("rejected with \(error), expected accept")
                    continue
                }
                rejected += 1
                // A repeated capabilities line is not visible on iOS. The case asserts only the rejection.
                guard vector.platform_dependent != true else {
                    continue
                }
                let rejection = FlagsSigningRejection.of(error)
                if rejection?.reason.rawValue != vector.sdk_reason {
                    differ("reason \(rejection?.reason.rawValue ?? "\(error)"), expected \(vector.sdk_reason ?? "") \(vector.rejection_reason ?? "")")
                } else if vector.rule_code_informative != true, rejection?.rule != vector.rejection_reason {
                    // A repeated field line arrives joined, so its rule code is informative.
                    differ("rule \(rejection?.rule ?? "none"), expected \(vector.rejection_reason ?? "")")
                }
            }
        }
        print("RFC 9421 corpus: \(acceptedCount) accepted, \(rejected) rejected, \(differences.count) differences")
        XCTAssertEqual(acceptedCount, 73)
        XCTAssertEqual(rejected, 205)
        return differences
    }
}
