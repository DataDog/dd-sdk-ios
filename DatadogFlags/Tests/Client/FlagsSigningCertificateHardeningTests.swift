/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@testable import DatadogFlags

/// Malformed input, integer limits and mutation fuzzing of the v1 certificate parser and chain rules.
final class FlagsSigningCertificateHardeningTests: XCTestCase {
    // MARK: - Helpers

    /// A DER element with a minimal length.
    private func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        var header: [UInt8] = [tag]
        if content.count < 128 {
            header.append(UInt8(content.count))
        } else {
            var length: [UInt8] = []
            var n = content.count
            while n > 0 {
                length.insert(UInt8(n & 255), at: 0)
                n >>= 8
            }
            header.append(128 | UInt8(length.count))
            header += length
        }
        return header + content
    }

    private func parses(_ bytes: [UInt8]) -> Bool { (try? FlagsSigningDER.parse(Data(bytes))) != nil }

    /// The OCTET STRING node of an extension with the value `bytes`.
    private func extensionValue(_ bytes: [UInt8]) throws -> FlagsSigningDER { try FlagsSigningDER.parse(Data(tlv(4, bytes))) }

    private struct Chain {
        let leaf: Data
        let intermediates: [Data]
        let trust: FlagsSigningChainVerifier.Trust
        let now: UInt64
    }

    /// The two-intermediate chain of the feature-flags-v1 corpus and the root that issued it.
    private func chain() throws -> Chain {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "chain_2_intermediates")
        XCTAssertEqual(c.intermediates.count, 2)
        let chain = Chain(leaf: c.leaf, intermediates: c.intermediates, trust: c.trust, now: c.now)
        try check(chain)
        return chain
    }

    @discardableResult
    private func check(_ chain: Chain) throws -> FlagsSigningChainVerifier.VerifiedChain {
        let result = FlagsSigningChainVerifier.verifyChain(
            leaf: chain.leaf,
            intermediates: chain.intermediates,
            trust: chain.trust,
            created: chain.now,
            expires: chain.now + 60,
            now: TimeInterval(chain.now)
        )
        return try result.get()
    }

    // MARK: - DER lengths and limits

    func testLengthForms() {
        let value: [UInt8] = Array(repeating: 0, count: 200)
        XCTAssertTrue(parses([4, 1, 0xAA]))
        XCTAssertTrue(parses([4, 0x81, 200] + value))
        XCTAssertTrue(parses([4, 0x82, 0x01, 0x2C] + Array(repeating: 0, count: 300)))
        let rejected: [(String, [UInt8])] = [
            ("indefinite length", [48, 0x80, 0, 0]),
            ("long form for a short length", [4, 0x81, 1, 0xAA]),
            ("leading zero in the length", [4, 0x82, 0, 200] + value),
            ("four length bytes", [4, 0x84, 0, 0, 0, 1, 0xAA]),
            ("0xFF length byte", [4, 0xFF]),
            ("truncated length bytes", [4, 0x82, 1]),
            ("length past the end", [4, 5, 1]),
            ("length 2^24 - 1 past the end", [4, 0x83, 0xFF, 0xFF, 0xFF, 1]),
            ("high tag number", [0x1F, 1, 0]),
            ("tag only", [48]),
            ("empty", []),
            ("trailing byte", [4, 1, 0xAA, 0]),
        ]
        for (name, bytes) in rejected {
            XCTAssertFalse(parses(bytes), name)
        }
    }

    func testSizeDepthAndNodeLimits() {
        // 4,096 bytes are allowed, 4,097 are not.
        XCTAssertTrue(parses([4, 0x82, 0x0F, 0xFC] + Array(repeating: 0, count: 4_092)))
        XCTAssertFalse(parses([4, 0x82, 0x0F, 0xFD] + Array(repeating: 0, count: 4_093)))
        // 24 nested levels below the top element are allowed, 25 are not.
        func nested(_ depth: Int) -> [UInt8] {
            var bytes: [UInt8] = [5, 0]
            for _ in 0..<depth { bytes = tlv(48, bytes) }
            return bytes
        }
        XCTAssertTrue(parses(nested(24)))
        XCTAssertFalse(parses(nested(25)))
        // 512 nodes are allowed, 513 are not.
        XCTAssertTrue(parses(tlv(48, Array(repeating: [5, 0], count: 511).flatMap { $0 })))
        XCTAssertFalse(parses(tlv(48, Array(repeating: [5, 0], count: 512).flatMap { $0 })))
    }

    func testPrimitiveRules() {
        let rejected: [(String, [UInt8])] = [
            ("BOOLEAN 0x01", [1, 1, 1]),
            ("empty INTEGER", [2, 0]),
            ("non-minimal INTEGER", [2, 2, 0, 1]),
            ("non-minimal negative INTEGER", [2, 2, 0xFF, 0x80]),
            ("BIT STRING with 8 unused bits", [3, 2, 8, 0]),
            ("BIT STRING with set padding bits", [3, 2, 1, 1]),
            ("empty BIT STRING with unused bits", [3, 1, 1]),
            ("NULL with content", [5, 1, 0]),
            ("OID with a 0x80 first byte", [6, 2, 0x80, 1]),
            ("OID ending in a continuation byte", [6, 2, 0x2A, 0x86]),
            ("constructed universal tag that is not SEQUENCE or SET", [0x24, 0]),
            ("SET OF out of order", tlv(49, [4, 1, 2] + [4, 1, 1])),
        ]
        for (name, bytes) in rejected {
            XCTAssertFalse(parses(bytes), name)
        }
        XCTAssertTrue(parses(tlv(49, [4, 1, 1] + [4, 1, 2])))
        XCTAssertTrue(parses([3, 2, 7, 0x80]))
        XCTAssertTrue(parses([2, 2, 0, 0x80]))
        // libdd-rc does not read an unused INTEGER, so the certificate and extension parses accept a non-minimal one.
        for integer: [UInt8] in [[2, 2, 0, 1], [2, 2, 0xFF, 0x80], tlv(48, [2, 2, 0, 1])] {
            XCTAssertNoThrow(try FlagsSigningDER.parse(Data(integer), checksIntegers: false), "\(integer)")
        }
        XCTAssertThrowsError(try FlagsSigningDER.parse(Data([2, 0]), checksIntegers: false))
        // webpki does not check the SET OF order in a name RDN, in a SAN entry or in a nameConstraints base.
        let unsorted = Data(tlv(49, [4, 1, 2] + [4, 1, 1]))
        XCTAssertNoThrow(try FlagsSigningDER.parse(unsorted, checksSetOrder: false))
        XCTAssertThrowsError(try FlagsSigningDER.parse(unsorted))
    }

    // MARK: - basicConstraints path length

    func testPathLengthIsZeroTo255() throws {
        func basicConstraints(_ content: [UInt8]) throws -> (isCA: Bool, pathLength: Int?) {
            try FlagsSigningCertificate.basicConstraints(extensionValue(tlv(48, content)), .intermediateBasicConstraints)
        }
        func pathLength(_ integer: [UInt8]) throws -> Int? { try basicConstraints([1, 1, 255] + tlv(2, integer)).pathLength }
        XCTAssertEqual(try pathLength([0]), 0)
        XCTAssertEqual(try pathLength([0x7F]), 127)
        XCTAssertEqual(try pathLength([0, 0xFF]), 255)
        // Above 255 is `Int.max`, so the path length rule rejects it with no overflow (webpki reads one byte).
        for large: [UInt8] in [[1, 0], [0x7F, 0xFF, 0xFF, 0xFF], [0, 0x80, 0, 0, 0], [1] + Array(repeating: 0, count: 8)] {
            XCTAssertEqual(try pathLength(large), Int.max, "\(large)")
        }
        // A negative value is the basicConstraints rule. A non-minimal value is not DER.
        for negative: [UInt8] in [[0xFF], [0x80, 0, 0, 0, 0]] {
            XCTAssertThrowsError(try pathLength(negative)) {
                XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.intermediateBasicConstraints))
            }
        }
        XCTAssertThrowsError(try pathLength([0, 1])) {
            XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.certificateEncoding))
        }
        // The decode reads a path length without cA TRUE. The role rules reject it on the leaf and an intermediate.
        XCTAssertTrue(try basicConstraints(tlv(2, [1])) == (false, 1))
    }

    // MARK: - Time

    func testTimeValues() throws {
        func seconds(_ tag: UInt8, _ text: String) throws -> TimeInterval {
            try FlagsSigningCertificate.time(tag: tag, content: Data(text.utf8))
        }
        XCTAssertEqual(try seconds(23, "700101000000Z"), 0)
        XCTAssertEqual(try seconds(23, "491231235959Z"), 2_524_607_999)
        XCTAssertEqual(try seconds(24, "20261201000000Z"), 1_796_083_200)
        XCTAssertEqual(try seconds(24, "20240229120000Z"), 1_709_208_000)
        XCTAssertEqual(try seconds(24, "20000229000000Z"), 951_782_400)
        XCTAssertEqual(try seconds(24, "99991231235959Z"), 253_402_300_799)
        let invalidTimes: [(UInt8, String)] = [
            (24, "21000229000000Z"), (24, "20230229000000Z"), (24, "20261201000060Z"),
            (24, "20261201240000Z"), (24, "20261301000000Z"), (24, "20261200000000Z"),
            (24, "00000101000000Z"), (24, "00010101000000Z"), (24, "19691231235959Z"), (23, "691231235959Z"),
            (23, "500101000000Z"), (24, "2026120100000Z"), (24, "20261201000000+"),
            (23, "261201000000"), (23, "26120100000aZ"), (22, "261201000000Z")
        ]
        for (tag, text) in invalidTimes {
            XCTAssertThrowsError(try seconds(tag, text), text)
        }
    }

    // MARK: - Certificates

    func testTruncationAndTrailingDataAreRejectedForEveryLength() throws {
        let chain = try chain()
        for der in [chain.leaf] + chain.intermediates {
            let bytes = [UInt8](der)
            for length in 0..<bytes.count {
                XCTAssertFalse(parses(Array(bytes[0..<length])), "prefix of \(length) bytes")
            }
            XCTAssertFalse(parses(bytes + [0]))
        }
    }

    func testParsedTreeKeepsTheExactBytes() throws {
        let chain = try chain()
        func rebuild(_ node: FlagsSigningDER) -> [UInt8] {
            node.children.isEmpty ? [UInt8](node.raw) : tlv(node.tag, node.children.flatMap(rebuild))
        }
        for der in [chain.leaf] + chain.trust.roots + chain.intermediates {
            let node = try FlagsSigningDER.parse(der)
            XCTAssertEqual(Data(rebuild(node)), der)
            XCTAssertEqual(node.raw, der)
        }
    }

    /// A deterministic PRNG (SplitMix64), so that a failure can be replayed.
    private struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func mutate(_ input: [UInt8], _ rng: inout SplitMix64) -> [UInt8] {
        var bytes = input
        for _ in 0..<Int.random(in: 1...3, using: &rng) {
            guard !bytes.isEmpty else {
                break
            }
            let i = Int.random(in: 0..<bytes.count, using: &rng)
            switch Int.random(in: 0..<6, using: &rng) {
            case 0: bytes[i] ^= 1 << UInt8.random(in: 0..<8, using: &rng)
            case 1: bytes[i] = UInt8.random(in: 0...255, using: &rng)
            case 2: bytes.insert(UInt8.random(in: 0...255, using: &rng), at: i)
            case 3: bytes.remove(at: i)
            case 4: bytes.removeLast(Int.random(in: 1...bytes.count, using: &rng))
            default: bytes[i] = [0x00, 0x7F, 0x80, 0x81, 0x82, 0x83, 0x84, 0xFF].randomElement(using: &rng)!
            }
        }
        return bytes
    }

    /// No mutation of a chain certificate verifies, unless the mutation left the bytes unchanged.
    /// Every mutated input also goes through each parser entry point, which must not trap.
    func testMutatedChainsNeverVerify() throws {
        let chain = try chain()
        let iterations = ProcessInfo.processInfo.environment["FUZZ_ITERATIONS"].flatMap(Int.init) ?? 1_500
        var rng = SplitMix64(state: 1)
        var rejected = 0, unchanged = 0
        for i in 0..<iterations {
            let target = i % 3
            var mutated = chain
            switch target {
            case 0: mutated = Chain(leaf: Data(mutate([UInt8](chain.leaf), &rng)), intermediates: chain.intermediates, trust: chain.trust, now: chain.now)
            case 1:
                var intermediates = chain.intermediates
                intermediates[0] = Data(mutate([UInt8](intermediates[0]), &rng))
                mutated = Chain(leaf: chain.leaf, intermediates: intermediates, trust: chain.trust, now: chain.now)
            default:
                var intermediates = chain.intermediates
                intermediates[intermediates.count - 1] = Data(mutate([UInt8](intermediates[intermediates.count - 1]), &rng))
                mutated = Chain(leaf: chain.leaf, intermediates: intermediates, trust: chain.trust, now: chain.now)
            }
            for der in [mutated.leaf] + mutated.intermediates {
                _ = try? FlagsSigningDER.parse(der)
                if let value = try? extensionValue([UInt8](der)) {
                    _ = try? FlagsSigningCertificate.basicConstraints(value, .leafBasicConstraints)
                    _ = try? FlagsSigningCertificate.extendedKeyUsages(value, .leafEKU)
                }
                _ = FlagsSigningCertificate.isStrictSignature(der)
                for role in [FlagsSigningCertificate.Role.leaf, .intermediate, .anchor] {
                    _ = try? FlagsSigningCertificate(der: der, role: role)
                }
            }
            if (try? check(mutated)) != nil {
                let same = mutated.leaf == chain.leaf && mutated.intermediates == chain.intermediates
                XCTAssertTrue(same, "iteration \(i) verified a mutated chain")
                unchanged += 1
            } else {
                rejected += 1
            }
        }
        print("mutated chains: \(iterations) inputs, \(rejected) rejected, \(unchanged) unchanged")
    }

    func testRandomBytesNeverTrap() {
        var rng = SplitMix64(state: 2)
        for _ in 0..<5_000 {
            let bytes = (0..<Int.random(in: 0..<600, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            let data = Data(bytes)
            _ = try? FlagsSigningDER.parse(data)
            for role in [FlagsSigningCertificate.Role.leaf, .intermediate, .anchor] {
                _ = try? FlagsSigningCertificate(der: data, role: role)
            }
        }
    }

    // MARK: - Verify time

    /// The chain check (four certificate parses, three ECDSA P-256 verifications and the chain rules):
    /// the first call and the median of the next 200 calls.
    func testChainCheckTime() throws {
        let chain = try chain()
        func elapsed(_ body: () throws -> Void) rethrows -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            try body()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        }
        let first = try elapsed { try check(chain) }
        var samples: [Double] = []
        for _ in 0..<200 {
            samples.append(try elapsed { try check(chain) })
        }
        samples.sort()
        print(String(format: "chain check: first %.3f ms, steady median %.3f ms, p90 %.3f ms", first, samples[100], samples[180]))
    }
}
