/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
@testable import DatadogFlags

/// Mutation fuzzing of the `valid` vector. The property: a mutation is never
/// accepted, unless it leaves the verified data unchanged.
///
/// The seed is fixed, so a failure can be replayed. Set `FUZZ_ITERATIONS` to
/// run more iterations per target (default 2000).
final class FuzzTests: XCTestCase {
    static let iterations = ProcessInfo.processInfo.environment["FUZZ_ITERATIONS"].flatMap(Int.init) ?? 2000

    private static func mutate(_ input: [UInt8], _ rng: inout SplitMix64) -> [UInt8] {
        var bytes = input
        let operations = Int.random(in: 1...4, using: &rng)
        for _ in 0..<operations {
            switch Int.random(in: 0..<7, using: &rng) {
            case 0 where !bytes.isEmpty: // flip one bit
                let i = Int.random(in: 0..<bytes.count, using: &rng)
                bytes[i] ^= 1 << UInt8.random(in: 0..<8, using: &rng)
            case 1 where !bytes.isEmpty: // set one byte
                bytes[Int.random(in: 0..<bytes.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng)
            case 2: // insert one byte
                bytes.insert(UInt8.random(in: 0...255, using: &rng), at: Int.random(in: 0...bytes.count, using: &rng))
            case 3 where !bytes.isEmpty: // delete one byte
                bytes.remove(at: Int.random(in: 0..<bytes.count, using: &rng))
            case 4 where !bytes.isEmpty: // truncate
                bytes.removeLast(Int.random(in: 1...bytes.count, using: &rng))
            case 5 where bytes.count > 1: // duplicate a range
                let a = Int.random(in: 0..<bytes.count, using: &rng)
                let b = Int.random(in: a..<Swift.min(bytes.count, a + 16), using: &rng)
                bytes.insert(contentsOf: bytes[a...b], at: a)
            case 6 where !bytes.isEmpty: // set a DER length-like byte to a boundary value
                bytes[Int.random(in: 0..<bytes.count, using: &rng)] = [0x00, 0x7F, 0x80, 0x81, 0x82, 0xFF].randomElement(using: &rng)!
            default:
                break
            }
        }
        return bytes
    }

    private enum Target: CaseIterable { case payload, envelope, leaf, intermediate, all }

    private func run(_ target: Target, seed: UInt64) throws {
        let c = Fixtures.validCase()
        let payload = [UInt8](c.payload), envelope = [UInt8](c.detachedSignature)
        let leaf = [UInt8](c.certs[0]), intermediate = [UInt8](c.certs[1])
        let original = try DetachedSignature(protobuf: envelope)
        var rng = SplitMix64(seed: seed)
        var rejected = 0, acceptedUnchanged = 0
        var kinds: [RejectKind: Int] = [:]

        for i in 0..<Self.iterations {
            var p = payload, e = envelope, l = leaf, m = intermediate
            switch target {
            case .payload: p = Self.mutate(p, &rng)
            case .envelope: e = Self.mutate(e, &rng)
            case .leaf: l = Self.mutate(l, &rng)
            case .intermediate: m = Self.mutate(m, &rng)
            case .all:
                p = Self.mutate(p, &rng); e = Self.mutate(e, &rng)
                l = Self.mutate(l, &rng); m = Self.mutate(m, &rng)
            }
            let v = try SignedPayloadVerifier(
                trustedRootsDER: Fixtures.trustedRoots,
                endpointHostname: c.endpointHostname,
                clock: { Fixtures.verificationTime }
            )
            v.addCertificates([Data(l), Data(m)])
            let result = v.verify(payload: Data(p), detachedSignature: Data(e))
            if result.isAccepted {
                // Only an unchanged input can be accepted. A mutated envelope can
                // still decode to the same fields (for example, a padded varint).
                let sameEnvelope = (try? DetachedSignature(protobuf: e)) == original
                let unchanged = p == payload && l == leaf && m == intermediate && sameEnvelope
                XCTAssertTrue(unchanged, "\(target) iteration \(i) (seed \(seed)) accepted a mutated input")
                acceptedUnchanged += 1
            } else {
                rejected += 1
                kinds[result.kind!, default: 0] += 1
            }
        }
        let summary = kinds.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print("fuzz \(target): \(Self.iterations) mutations, \(rejected) rejected, \(acceptedUnchanged) accepted unchanged [\(summary)]")
    }

    func testFuzzPayload() throws { try run(.payload, seed: 1) }
    func testFuzzEnvelope() throws { try run(.envelope, seed: 2) }
    func testFuzzLeafCertificate() throws { try run(.leaf, seed: 3) }
    func testFuzzIntermediateCertificate() throws { try run(.intermediate, seed: 4) }
    func testFuzzAllInputs() throws { try run(.all, seed: 5) }

    /// Random bytes into every parser. The parsers must not crash.
    func testParsersOnRandomBytes() {
        var rng = SplitMix64(seed: 6)
        let seeds = Fixtures.cases.flatMap { $0.certs }.map { [UInt8]($0) }
        for i in 0..<Self.iterations * 5 {
            let bytes: [UInt8] = i % 2 == 0
                ? (0..<Int.random(in: 0..<300, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
                : Self.mutate(seeds.randomElement(using: &rng)!, &rng)
            _ = try? X509Certificate(der: bytes)
            _ = try? DetachedSignature(protobuf: bytes)
            _ = try? ECDSA.publicKey(fromSPKI: bytes)
            _ = try? ECDSA.checkSignatureEncoding(bytes, curve: .p256)
            var r = DERReader(bytes: bytes)
            while let _ = try? r.read() {}
        }
    }

    /// The clock property: the valid case is accepted only inside every validity window.
    func testClockProperty() throws {
        let c = Fixtures.validCase()
        var rng = SplitMix64(seed: 7)
        let start: Int64 = 1_735_689_600, end: Int64 = 2_019_686_400
        for _ in 0..<200 {
            let t = Int64.random(in: 0...4_000_000_000, using: &rng)
            let v = try Fixtures.verifier(for: c, time: Date(timeIntervalSince1970: TimeInterval(t)))
            let accepted = v.verify(payload: c.payload, detachedSignature: c.detachedSignature).isAccepted
            XCTAssertEqual(accepted, t >= start && t <= end, "time \(t)")
        }
    }

    /// Every reject vector stays rejected under random extra certificates in the cache.
    /// `missing_intermediate` is left out: the extra certificates can include the
    /// missing intermediate, and then the chain is valid.
    func testRejectVectorsStayRejectedWithExtraCertificates() throws {
        let all = Fixtures.cases.flatMap { $0.certs } + Fixtures.trustedRoots
        var rng = SplitMix64(seed: 8)
        for c in Fixtures.cases where !c.expectedAccept && c.name != "missing_intermediate" {
            for _ in 0..<10 {
                let v = try Fixtures.verifier(for: c)
                v.addCertificates((0..<4).map { _ in all.randomElement(using: &rng)! })
                let result = v.verify(payload: c.payload, detachedSignature: c.detachedSignature)
                XCTAssertFalse(result.isAccepted, c.name)
            }
        }
    }
}
