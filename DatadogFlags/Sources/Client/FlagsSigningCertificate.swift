/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Response-signing reason codes. The raw values are the shared kebab-case codes of all Datadog flags SDKs.
internal enum FlagsSigningError: String, Error {
    case unsupportedRequest = "unsupported-request"
    case unavailableCrypto = "unavailable-crypto"
    case missingAnchor = "missing-anchor"
    case missingProof = "missing-proof"
    case invalidProof = "invalid-proof"
    case responseTooLarge = "response-too-large"
    case invalidCertificate = "invalid-certificate"
    case invalidSignature = "invalid-signature"
    case expiredProof = "expired-proof"
    case unsupportedSite = "unsupported-site"
    /// DRAFT wire: the leaf is older than the stored minimum leaf not-before value (the leaf floor).
    case revokedCertificate = "revoked-certificate"

    /// What failed, for the user log.
    var failure: String {
        switch self {
        case .unsupportedRequest: return "the SDK cannot sign this request shape"
        case .unavailableCrypto: return "the platform crypto API is not available"
        case .missingAnchor: return "no trusted root is configured for this site"
        case .missingProof: return "the response has no signature headers"
        case .invalidProof: return "the signature headers are present but not valid"
        case .responseTooLarge: return "the body is larger than the signed size limit"
        case .invalidCertificate:
            return "the certificate chain does not chain to the pinned root, or a chain rule fails"
        case .invalidSignature: return "the signature does not match the request and response"
        case .expiredProof: return "the proof is expired or not yet valid"
        case .unsupportedSite: return "signing is not available on this Datadog site"
        case .revokedCertificate: return "the leaf certificate is older than the minimum leaf not-before value"
        }
    }

    /// How to fix it, for the user log.
    var hint: String {
        switch self {
        case .unsupportedRequest: return "Use the default flags endpoint and request options"
        case .unavailableCrypto: return "Use a supported OS version"
        case .missingAnchor: return "Response signing supports only the staging site in this release"
        case .missingProof:
            return "A proxy, CDN or custom endpoint removed the signature headers, or the organization is not enrolled"
        case .invalidProof: return "A proxy or CDN changed the response headers"
        case .responseTooLarge: return "Contact Datadog support"
        case .invalidCertificate:
            return "The response did not come from Datadog, or the network intercepts TLS. Contact Datadog support"
        case .invalidSignature: return "The response changed in transit"
        case .expiredProof: return "Check the device clock"
        case .unsupportedSite:
            return "Response signing supports only the staging site in this release. Production is not supported yet"
        case .revokedCertificate: return "The draft revocation rule rejected this certificate"
        }
    }

    /// The public reason of `FlagsError.responseSigningFailed`, with the same code.
    var publicReason: Flags.ResponseSigningFailureReason { .init(rawValue: rawValue) }

    /// `Flag response signing failed (<code>): <what failed>. <fix hint>.`
    var logMessage: String { "Flag response signing failed (\(rawValue)): \(failure). \(hint)." }
}

/// Bounded DER for the deliberately restricted assignment-signing certificate profile.
/// This is not a general PKIX path builder and never discovers trust from a response.
///
/// Every node refers to one shared byte buffer by index. The parser reads lengths as `UInt32` and
/// compares them with the remaining bytes before it adds them to an index, so no input can overflow an
/// `Int` or read out of bounds, also on 32-bit platforms (arm64_32 watchOS). Each input is at most
/// 4,096 bytes, the tree is at most 24 levels deep and has at most 512 nodes.
internal struct FlagsSigningDER {
    static let maximumSize = 4_096
    static let maximumDepth = 24
    static let maximumNodes = 512

    let tag: UInt8
    let bytes: [UInt8]
    /// The index of the tag byte.
    let start: Int
    /// The index of the first content byte.
    let contentStart: Int
    /// The index after the last content byte.
    let end: Int
    let children: [FlagsSigningDER]

    /// The full encoding (tag, length and content).
    var raw: Data { Data(bytes[start..<end]) }
    /// The content bytes.
    var content: Data { Data(bytes[contentStart..<end]) }
    var contentCount: Int { end - contentStart }
    var firstContentByte: UInt8? { contentStart < end ? bytes[contentStart] : nil }

    /// True if the full encoding is equal to `other`.
    func rawEquals(_ other: [UInt8]) -> Bool { Self.equal(bytes, start, end, other) }
    /// True if the content is equal to `other`.
    func contentEquals(_ other: [UInt8]) -> Bool { Self.equal(bytes, contentStart, end, other) }

    static func equal(_ bytes: [UInt8], _ from: Int, _ to: Int, _ other: [UInt8]) -> Bool {
        guard to - from == other.count else {
            return false
        }
        var index = 0
        while index < other.count {
            if bytes[from + index] != other[index] {
                return false
            }
            index += 1
        }
        return true
    }

    /// True if `bytes[a..<aEnd]` is strictly before `bytes[b..<bEnd]` in byte order (X.690 11.6 for SET OF).
    static func precedes(_ bytes: [UInt8], _ a: Int, _ aEnd: Int, _ b: Int, _ bEnd: Int) -> Bool {
        var i = a, j = b
        while i < aEnd && j < bEnd {
            if bytes[i] != bytes[j] {
                return bytes[i] < bytes[j]
            }
            i += 1
            j += 1
        }
        return i == aEnd && j < bEnd
    }

    static func parse(_ data: Data) throws -> FlagsSigningDER {
        let bytes = [UInt8](data)
        return try parse(bytes, 0, bytes.count)
    }

    /// Parses exactly one element from `bytes[from..<to]`. Node indexes refer to `bytes`.
    static func parse(_ bytes: [UInt8], _ from: Int, _ to: Int) throws -> FlagsSigningDER {
        guard from >= 0, from < to, to <= bytes.count, to - from <= maximumSize else {
            throw FlagsSigningError.invalidCertificate
        }
        var parser = Parser(bytes: bytes, offset: from)
        let result = try parser.read(limit: to, depth: 0)
        guard parser.offset == to else {
            throw FlagsSigningError.invalidCertificate
        }
        return result
    }

    private struct Parser {
        let bytes: [UInt8]
        var offset: Int
        var nodes = 0

        init(bytes: [UInt8], offset: Int) {
            self.bytes = bytes
            self.offset = offset
        }

        mutating func read(limit: Int, depth: Int) throws -> FlagsSigningDER {
            // `limit - offset` never overflows: 0 <= offset <= limit <= bytes.count.
            guard depth <= FlagsSigningDER.maximumDepth, nodes < FlagsSigningDER.maximumNodes, limit - offset >= 2 else {
                throw FlagsSigningError.invalidCertificate
            }
            nodes += 1
            let beginning = offset
            let tag = bytes[offset]
            let first = bytes[offset + 1]
            offset += 2
            guard tag & 31 != 31 else {
                throw FlagsSigningError.invalidCertificate
            }
            var length = UInt32(first)
            if first & 128 != 0 {
                // Long form: 1 to 3 length bytes, no leading zero, and a value of at least 128.
                let count = Int(first & 127)
                guard count >= 1, count <= 3, limit - offset >= count, bytes[offset] != 0 else {
                    throw FlagsSigningError.invalidCertificate
                }
                length = 0
                for _ in 0..<count {
                    // At most 3 bytes, so the value stays below 2^24.
                    length = length << 8 | UInt32(bytes[offset])
                    offset += 1
                }
                guard length >= 128 else {
                    throw FlagsSigningError.invalidCertificate
                }
            }
            // Compare before the addition, so the end index cannot overflow.
            guard length <= UInt32(limit - offset) else {
                throw FlagsSigningError.invalidCertificate
            }
            let start = offset
            let end = start + Int(length)
            var children: [FlagsSigningDER] = []
            if tag & 32 != 0 {
                guard tag & 192 != 0 || tag == 48 || tag == 49 else {
                    throw FlagsSigningError.invalidCertificate
                }
                while offset < end { children.append(try read(limit: end, depth: depth + 1)) }
                if tag == 49 {
                    var index = 1
                    while index < children.count {
                        let previous = children[index - 1], current = children[index]
                        guard !FlagsSigningDER.precedes(bytes, current.start, current.end, previous.start, previous.end) else {
                            throw FlagsSigningError.invalidCertificate
                        }
                        index += 1
                    }
                }
            } else {
                offset = end
                try checkPrimitive(tag: tag, start: start, end: end)
            }
            return FlagsSigningDER(tag: tag, bytes: bytes, start: beginning, contentStart: start, end: end, children: children)
        }

        private func checkPrimitive(tag: UInt8, start: Int, end: Int) throws {
            let length = end - start
            switch tag {
            case 1:
                guard length == 1, bytes[start] == 0 || bytes[start] == 255 else {
                    throw FlagsSigningError.invalidCertificate
                }
            case 2:
                guard length > 0 else {
                    throw FlagsSigningError.invalidCertificate
                }
                if length > 1 {
                    guard !(bytes[start] == 0 && bytes[start + 1] & 128 == 0),
                        !(bytes[start] == 255 && bytes[start + 1] & 128 != 0)
                    else {
                        throw FlagsSigningError.invalidCertificate
                    }
                }
            case 3:
                // `bytes[start] <= 7` is checked first, so the shift stays inside a UInt8.
                guard length > 0, bytes[start] <= 7, length > 1 || bytes[start] == 0,
                    bytes[end - 1] & ((UInt8(1) << bytes[start]) &- 1) == 0
                else {
                    throw FlagsSigningError.invalidCertificate
                }
            case 5:
                guard length == 0 else {
                    throw FlagsSigningError.invalidCertificate
                }
            case 23, 24:
                // Every UTCTime and GeneralizedTime must be valid, not only the Validity dates.
                _ = try FlagsSigningCertificate.time(tag: tag, bytes: bytes, start: start, end: end)
            case 6:
                guard length > 0, bytes[end - 1] & 128 == 0 else {
                    throw FlagsSigningError.invalidCertificate
                }
                var index = start
                while index < end {
                    if bytes[index] == 128 && (index == start || bytes[index - 1] & 128 == 0) {
                        throw FlagsSigningError.invalidCertificate
                    }
                    index += 1
                }
            default: break
            }
        }
    }
}

internal struct FlagsSigningCertificate {
    enum Role { case leaf, intermediate, anchor }
    let tbs: Data
    let signature: Data
    let publicKey: Data
    let subject: Data
    let issuer: Data
    let notBefore: TimeInterval
    let notAfter: TimeInterval
    let subjectKeyID: Data?
    let authorityKeyID: Data?
    /// Decoded basicConstraints pathLenConstraint. Required for intermediates; optional for anchors.
    let pathLength: Int?
    /// The leaf SAN dNSName entries, in ASCII lowercase. Empty for an issuer.
    let dnsNames: [String]
    /// The permitted dNSName subtrees of an intermediate nameConstraints, in ASCII lowercase. `nil` when absent.
    let permittedSubtrees: [String]?

    private static let signatureAlgorithm: [UInt8] = [48, 10, 6, 8, 42, 134, 72, 206, 61, 4, 3, 2]
    private static let publicKeyAlgorithm: [UInt8] = [
        48, 19, 6, 7, 42, 134, 72, 206, 61, 2, 1, 6, 8, 42, 134, 72, 206, 61, 3, 1, 7
    ]
    private static let version3: [UInt8] = [160, 3, 2, 1, 2]
    private static let criticalTrue: [UInt8] = [1, 1, 255]
    private static let leafKeyUsage: [UInt8] = [3, 2, 7, 128]
    private static let issuerKeyUsage: [UInt8] = [3, 2, 1, 6]
    /// The earlier FFE assignment-signing EKU OID `1.3.6.1.4.1.99999.1.1`, as OID content bytes. It is a placeholder
    /// in an arc that Datadog does not own. It no longer replaces codeSigning on the leaf or an intermediate.
    static let assignmentSigningUsage = Data([43, 6, 1, 4, 1, 134, 141, 31, 1, 1])
    /// anyExtendedKeyUsage 2.5.29.37.0, OID content bytes.
    static let anyExtendedKeyUsage = Data([85, 29, 37, 0])
    /// id-kp-codeSigning 1.3.6.1.5.5.7.3.3, OID content bytes. The RC certificate profile leaf EKU.
    static let codeSigningUsage = Data([43, 6, 1, 5, 5, 7, 3, 3])

    // id-ce extension numbers (2.5.29.x).
    private static let subjectKeyIdentifierID: UInt8 = 14
    private static let keyUsageID: UInt8 = 15
    private static let subjectAltNameID: UInt8 = 17
    private static let basicConstraintsID: UInt8 = 19
    private static let nameConstraintsID: UInt8 = 30
    private static let authorityKeyIdentifierID: UInt8 = 35
    private static let extendedKeyUsageID: UInt8 = 37
    /// policyMappings, policyConstraints and inhibitAnyPolicy: a reject, also when not critical.
    private static let rejectedIDs: [UInt8] = [33, 36, 54]
    /// The extensions that may be critical.
    private static let understoodIDs: [UInt8] = [19, 15, 37, 14, 35, 17, 30]
    /// GeneralName `[2] dNSName`, implicit IA5String.
    private static let dnsNameTag: UInt8 = 0x82

    init(der: Data, role: Role) throws {
        let outer = try FlagsSigningDER.parse(der)
        guard outer.tag == 48, outer.children.count == 3 else {
            throw FlagsSigningError.invalidCertificate
        }
        let body = outer.children[0]
        let fields = body.children
        guard body.tag == 48, fields.count == 7 || fields.count == 8,
            fields[0].rawEquals(Self.version3),
            fields[1].tag == 2, fields[1].contentCount > 0, fields[1].contentCount <= 20,
            let serialFirst = fields[1].firstContentByte, serialFirst & 128 == 0,
            !Self.allZero(fields[1]),
            fields[2].rawEquals(Self.signatureAlgorithm),
            outer.children[1].rawEquals(Self.signatureAlgorithm),
            outer.children[2].tag == 3, outer.children[2].firstContentByte == 0,
            fields[3].tag == 48, fields[5].tag == 48,
            fields[4].tag == 48, fields[4].children.count == 2,
            fields[6].tag == 48, fields[6].children.count == 2,
            fields[6].children[0].rawEquals(Self.publicKeyAlgorithm),
            fields[6].children[1].tag == 3, fields[6].children[1].contentCount == 66,
            fields[6].children[1].firstContentByte == 0
        else {
            throw FlagsSigningError.invalidCertificate
        }
        try Self.validateName(fields[3])
        try Self.validateName(fields[5])
        let bytes = outer.bytes
        tbs = body.raw
        let signatureBits = outer.children[2]
        signature = Data(bytes[(signatureBits.contentStart + 1)..<signatureBits.end])
        // A certificate signature that is not valid DER ECDSA is a chain failure (`chain-link`), not a response
        // signature failure.
        guard (try? Self.validateSignature(signature)) != nil else {
            throw FlagsSigningError.invalidCertificate
        }
        let key = fields[6].children[1]
        guard bytes[key.contentStart + 1] == 4 else {
            throw FlagsSigningError.invalidCertificate
        }
        publicKey = Data(bytes[(key.contentStart + 1)..<key.end])
        issuer = fields[3].raw
        subject = fields[5].raw
        notBefore = try Self.date(fields[4].children[0])
        notAfter = try Self.date(fields[4].children[1])
        guard notBefore < notAfter else {
            throw FlagsSigningError.invalidCertificate
        }
        var extensionItems: [FlagsSigningDER] = []
        if fields.count == 8 {
            guard fields[7].tag == 163, fields[7].children.count == 1, fields[7].children[0].tag == 48 else {
                throw FlagsSigningError.invalidCertificate
            }
            extensionItems = fields[7].children[0].children
        }
        // The value (an OCTET STRING node) and the critical flag of each id-ce extension that the rules read.
        var basic: (critical: Bool, value: FlagsSigningDER)?
        var usage: (critical: Bool, value: FlagsSigningDER)?
        var purpose: FlagsSigningDER?
        var skiValue: FlagsSigningDER?
        var akiValue: FlagsSigningDER?
        var sanValue: FlagsSigningDER?
        var constraints: (critical: Bool, value: FlagsSigningDER)?
        var seen: [FlagsSigningDER] = []
        for item in extensionItems {
            guard item.tag == 48, item.children.count == 2 || item.children.count == 3,
                item.children[0].tag == 6
            else {
                throw FlagsSigningError.invalidCertificate
            }
            let oid = item.children[0]
            let critical = item.children.count == 3
            if critical {
                guard item.children[1].rawEquals(Self.criticalTrue) else {
                    throw FlagsSigningError.invalidCertificate
                }
            }
            guard let value = item.children.last, value.tag == 4,
                !seen.contains(where: { FlagsSigningDER.equal(bytes, $0.contentStart, $0.end, Array(bytes[oid.contentStart..<oid.end])) })
            else {
                throw FlagsSigningError.invalidCertificate
            }
            seen.append(oid)
            // Extension values are DER. The parse also checks every time value inside them.
            _ = try FlagsSigningDER.parse(bytes, value.contentStart, value.end)
            let id: UInt8? = oid.contentCount == 3 && bytes[oid.contentStart] == 85 && bytes[oid.contentStart + 1] == 29
                ? bytes[oid.contentStart + 2] : nil
            if let id, Self.rejectedIDs.contains(id) {
                throw FlagsSigningError.invalidCertificate
            }
            guard !critical || (id.map { Self.understoodIDs.contains($0) } ?? false) else {
                throw FlagsSigningError.invalidCertificate
            }
            switch id {
            case Self.basicConstraintsID: basic = (critical, value)
            case Self.keyUsageID: usage = (critical, value)
            case Self.extendedKeyUsageID: purpose = value
            case Self.subjectKeyIdentifierID: skiValue = value
            case Self.authorityKeyIdentifierID: akiValue = value
            case Self.subjectAltNameID: sanValue = value
            case Self.nameConstraintsID: constraints = (critical, value)
            default: break
            }
        }
        // The RC certificate profile, in the order of the profile: a critical nameConstraints with permitted dNSName
        // subtrees only, on an intermediate only; a leaf SAN with dNSName entries only; no SAN on an intermediate.
        if let constraints {
            guard role == .intermediate, constraints.critical, let subtrees = Self.permittedSubtrees(bytes, constraints.value) else {
                throw FlagsSigningRuleFailure(.invalidCertificate, "name-constraints")
            }
            permittedSubtrees = subtrees
        } else {
            permittedSubtrees = nil
        }
        if role == .leaf {
            guard let sanValue, let names = Self.dnsNames(bytes, sanValue) else {
                throw FlagsSigningRuleFailure(.invalidCertificate, "leaf-san")
            }
            dnsNames = names
        } else {
            // The SAN of the pinned root is not checked.
            guard role == .anchor || sanValue == nil else {
                throw FlagsSigningRuleFailure(.invalidCertificate, "intermediate-san")
            }
            dnsNames = []
        }
        if role != .anchor {
            guard let usage, usage.critical,
                role == .leaf || basic?.critical == true,
                usage.value.contentEquals(role == .leaf ? Self.leafKeyUsage : Self.issuerKeyUsage)
            else {
                throw FlagsSigningError.invalidCertificate
            }
        }
        let decoded = try basic.map { try Self.basicConstraints(bytes, $0.value) }
        switch role {
        case .leaf:
            // basicConstraints is optional on the leaf. When present, critical or not: cA FALSE and no path length.
            if let decoded {
                guard !decoded.isCA, decoded.pathLength == nil else {
                    throw FlagsSigningError.invalidCertificate
                }
            }
        case .intermediate:
            guard let decoded, decoded.isCA, decoded.pathLength != nil else {
                throw FlagsSigningError.invalidCertificate
            }
        case .anchor:
            break
        }
        pathLength = decoded?.pathLength
        switch role {
        case .leaf:
            // Required, and it contains codeSigning (webpki `required_if_present(codeSigning)`). Other OIDs are allowed.
            let usages = try purpose.map { try Self.extendedKeyUsages(bytes, $0) } ?? []
            guard usages.contains(Self.codeSigningUsage) else {
                throw FlagsSigningError.invalidCertificate
            }
        case .intermediate:
            // Optional. When present, it contains codeSigning, as webpki requires.
            if let purpose {
                guard try Self.extendedKeyUsages(bytes, purpose).contains(Self.codeSigningUsage) else {
                    throw FlagsSigningError.invalidCertificate
                }
            }
        case .anchor:
            // webpki does not check the EKU of a trust anchor. When present, it allows codeSigning, the earlier FFE
            // OID or anyExtendedKeyUsage.
            if let purpose {
                let usages = try Self.extendedKeyUsages(bytes, purpose)
                let allowed = [Self.assignmentSigningUsage, Self.codeSigningUsage, Self.anyExtendedKeyUsage]
                guard usages.contains(where: { allowed.contains($0) }) else {
                    throw FlagsSigningError.invalidCertificate
                }
            }
        }
        if let skiValue {
            let parsed = try FlagsSigningDER.parse(bytes, skiValue.contentStart, skiValue.end)
            guard parsed.tag == 4, parsed.contentCount > 0 else {
                throw FlagsSigningError.invalidCertificate
            }
            subjectKeyID = parsed.content
        } else {
            subjectKeyID = nil
        }
        if let akiValue {
            let parsed = try FlagsSigningDER.parse(bytes, akiValue.contentStart, akiValue.end)
            guard parsed.tag == 48, parsed.children.count == 1,
                parsed.children.allSatisfy({ $0.tag == 128 && $0.contentCount > 0 })
            else {
                throw FlagsSigningError.invalidCertificate
            }
            authorityKeyID = parsed.children.first?.content
        } else {
            authorityKeyID = nil
        }
        // The libdd-rc key identifier rules: the leaf and each intermediate have an SKI and an AKI keyIdentifier of
        // 16 to 64 bytes. A root needs an SKI of 16 to 64 bytes. Its AKI is optional.
        let keyIdentifierCounts = Self.minimumKeyIdentifierCount...Self.maximumKeyIdentifierCount
        guard subjectKeyID.map({ keyIdentifierCounts.contains($0.count) }) == true,
            role == .anchor || authorityKeyID.map({ keyIdentifierCounts.contains($0.count) }) == true
        else {
            throw FlagsSigningError.invalidCertificate
        }
    }

    static let minimumKeyIdentifierCount = 16
    static let maximumKeyIdentifierCount = 64
    /// The largest pathLenConstraint. webpki reads it as one byte.
    static let maximumPathLength = 255

    private static func allZero(_ node: FlagsSigningDER) -> Bool {
        var index = node.contentStart
        while index < node.end {
            if node.bytes[index] != 0 {
                return false
            }
            index += 1
        }
        return true
    }

    /// BasicConstraints ::= SEQUENCE { cA BOOLEAN DEFAULT FALSE, pathLenConstraint INTEGER (0..MAX) OPTIONAL }
    static func basicConstraints(_ value: Data) throws -> (isCA: Bool, pathLength: Int?) {
        let bytes = [UInt8](value)
        return try basicConstraints(bytes, try FlagsSigningDER.parse(bytes, 0, bytes.count), parsed: true)
    }

    /// `value` is the OCTET STRING node of the extension, or (with `parsed`) the parsed SEQUENCE.
    private static func basicConstraints(_ bytes: [UInt8], _ value: FlagsSigningDER, parsed: Bool = false) throws
        -> (isCA: Bool, pathLength: Int?) {
        let sequence = parsed ? value : try FlagsSigningDER.parse(bytes, value.contentStart, value.end)
        guard sequence.tag == 48, sequence.children.count <= 2 else {
            throw FlagsSigningError.invalidCertificate
        }
        var children = sequence.children[...]
        var isCA = false
        if let first = children.first, first.tag == 1 {
            // DER omits DEFAULT FALSE, so an encoded cA must be TRUE.
            guard first.contentEquals([255]) else {
                throw FlagsSigningError.invalidCertificate
            }
            isCA = true
            children = children.dropFirst()
        }
        var pathLength: Int?
        if let next = children.first {
            guard next.tag == 2, children.count == 1, isCA,
                let leading = next.firstContentByte, leading & 128 == 0
            else {
                throw FlagsSigningError.invalidCertificate
            }
            // 0 to 255, as webpki. In minimal DER, 255 is two content bytes.
            guard next.contentCount <= 2 else {
                throw FlagsSigningError.invalidCertificate
            }
            var value = 0
            for index in next.contentStart..<next.end {
                value = value << 8 | Int(bytes[index])
            }
            guard value <= maximumPathLength else {
                throw FlagsSigningError.invalidCertificate
            }
            pathLength = value
        }
        return (isCA, pathLength)
    }

    /// ExtKeyUsageSyntax ::= SEQUENCE SIZE (1..MAX) OF KeyPurposeId; returns OID content bytes.
    static func extendedKeyUsages(_ value: Data) throws -> [Data] {
        let bytes = [UInt8](value)
        return try extendedKeyUsages(bytes, try FlagsSigningDER.parse(bytes, 0, bytes.count), parsed: true)
    }

    private static func extendedKeyUsages(_ bytes: [UInt8], _ value: FlagsSigningDER, parsed: Bool = false) throws -> [Data] {
        let sequence = parsed ? value : try FlagsSigningDER.parse(bytes, value.contentStart, value.end)
        guard sequence.tag == 48, !sequence.children.isEmpty, sequence.children.allSatisfy({ $0.tag == 6 }) else {
            throw FlagsSigningError.invalidCertificate
        }
        return sequence.children.map(\.content)
    }

    /// SubjectAltName ::= GeneralNames, SEQUENCE SIZE (1..MAX) OF GeneralName. Returns the entries in ASCII
    /// lowercase, or `nil` when the SAN is empty or an entry is not a dNSName with a valid DNS name.
    private static func dnsNames(_ bytes: [UInt8], _ value: FlagsSigningDER) -> [String]? {
        guard let sequence = try? FlagsSigningDER.parse(bytes, value.contentStart, value.end),
            sequence.tag == 48, !sequence.children.isEmpty
        else {
            return nil
        }
        var names: [String] = []
        for name in sequence.children {
            guard name.tag == dnsNameTag, let text = asciiLowercase(name), isDNSName(text) else {
                return nil
            }
            names.append(text)
        }
        return names
    }

    /// NameConstraints ::= SEQUENCE { permittedSubtrees [0] GeneralSubtrees OPTIONAL, excludedSubtrees [1] ... }.
    /// The profile accepts only permittedSubtrees, where each GeneralSubtree is a dNSName base with no minimum
    /// or maximum. Each name is a valid DNS name.
    private static func permittedSubtrees(_ bytes: [UInt8], _ value: FlagsSigningDER) -> [String]? {
        guard let sequence = try? FlagsSigningDER.parse(bytes, value.contentStart, value.end),
            sequence.tag == 48, sequence.children.count == 1,
            let permitted = sequence.children.first, permitted.tag == 0xA0, !permitted.children.isEmpty
        else {
            return nil
        }
        var subtrees: [String] = []
        for subtree in permitted.children {
            guard subtree.tag == 48, subtree.children.count == 1, let base = subtree.children.first,
                base.tag == dnsNameTag, let name = asciiLowercase(base), isDNSName(name)
            else {
                return nil
            }
            subtrees.append(name)
        }
        return subtrees
    }

    /// The preferred name syntax (RFC 1034, RFC 1123): 1 to 253 bytes, labels of 1 to 63 letters, digits and
    /// hyphens, separated by dots, with no hyphen first or last in a label. webpki allows `_`; the profile does not.
    static func isDNSName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...253).contains(bytes.count) else {
            return false
        }
        return bytes.split(separator: 46, omittingEmptySubsequences: false).allSatisfy { label in
            (1...63).contains(label.count) && label.first != 45 && label.last != 45
                && label.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }
        }
    }

    /// The content of a primitive IA5String node in ASCII lowercase, or `nil` when it is empty or not ASCII.
    private static func asciiLowercase(_ node: FlagsSigningDER) -> String? {
        let content = [UInt8](node.content)
        guard !content.isEmpty, node.children.isEmpty, content.allSatisfy({ $0 > 0 && $0 < 128 }) else {
            return nil
        }
        return String(decoding: content.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
    }

    /// RFC 5280 dNSName constraint: the name equals the subtree, or ends with "." + the subtree.
    static func isInside(_ name: String, subtree: String) -> Bool {
        name == subtree || name.hasSuffix("." + subtree)
    }

    func validateLink(to parent: FlagsSigningCertificate) throws {
        guard issuer == parent.subject, notBefore >= parent.notBefore, notAfter <= parent.notAfter else {
            throw FlagsSigningError.invalidCertificate
        }
        // Each certificate's AKI equals its issuer's SKI. A root has no issuer in the chain.
        guard let authorityKeyID, authorityKeyID == parent.subjectKeyID else {
            throw FlagsSigningError.invalidCertificate
        }
    }

    static func validateSignature(_ data: Data) throws {
        guard data.count >= 8, data.count <= 72 else {
            throw FlagsSigningError.invalidSignature
        }
        let parsed = try FlagsSigningDER.parse(data)
        guard parsed.tag == 48, parsed.children.count == 2 else {
            throw FlagsSigningError.invalidSignature
        }
        for value in parsed.children {
            guard value.tag == 2, let first = value.firstContentByte, first & 128 == 0,
                value.contentCount <= (first == 0 ? 33 : 32), !allZero(value)
            else {
                throw FlagsSigningError.invalidSignature
            }
        }
    }

    private static func validateName(_ name: FlagsSigningDER) throws {
        for set in name.children {
            guard set.tag == 49, !set.children.isEmpty else {
                throw FlagsSigningError.invalidCertificate
            }
            for pair in set.children {
                guard pair.tag == 48, pair.children.count == 2, pair.children[0].tag == 6 else {
                    throw FlagsSigningError.invalidCertificate
                }
            }
        }
    }

    private static func date(_ value: FlagsSigningDER) throws -> TimeInterval {
        try time(tag: value.tag, bytes: value.bytes, start: value.contentStart, end: value.end)
    }

    /// Parses a UTCTime (tag 23, YYMMDDHHMMSSZ) or GeneralizedTime (tag 24, YYYYMMDDHHMMSSZ) in the
    /// strict DER `Z` form, as Unix seconds. The calendar is the proleptic Gregorian calendar, years 1970 to 9999. A
    /// time before 1970 is a reject, as in webpki, also in an extension value.
    /// Integer arithmetic only: no `DateFormatter`, so no locale or calendar state and no allocation.
    static func time(tag: UInt8, content: Data) throws -> TimeInterval {
        let bytes = [UInt8](content)
        return try time(tag: tag, bytes: bytes, start: 0, end: bytes.count)
    }

    static func time(tag: UInt8, bytes: [UInt8], start: Int, end: Int) throws -> TimeInterval {
        let length = end - start
        guard tag == 23 || tag == 24, length == (tag == 23 ? 13 : 15), bytes[end - 1] == 90 else {
            throw FlagsSigningError.invalidCertificate
        }
        var index = start
        func digits(_ count: Int) throws -> Int32 {
            var value: Int32 = 0
            for _ in 0..<count {
                let c = bytes[index]
                guard c >= 48, c <= 57 else {
                    throw FlagsSigningError.invalidCertificate
                }
                value = value * 10 + Int32(c - 48)
                index += 1
            }
            return value
        }
        var year: Int32
        if tag == 23 {
            year = try digits(2)
            year += year >= 50 ? 1_900 : 2_000
        } else {
            year = try digits(4)
        }
        let month = try digits(2), day = try digits(2)
        let hour = try digits(2), minute = try digits(2), second = try digits(2)
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let monthDays: Int32
        switch month {
        case 2: monthDays = leap ? 29 : 28
        case 4, 6, 9, 11: monthDays = 30
        default: monthDays = 31
        }
        guard year >= 1_970, month >= 1, month <= 12, day >= 1, day <= monthDays,
            hour <= 23, minute <= 59, second <= 59
        else {
            throw FlagsSigningError.invalidCertificate
        }
        // Days since 1970-01-01 (Howard Hinnant's days_from_civil), in Int64.
        let y = Int64(month <= 2 ? year - 1 : year)
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let shiftedMonth = Int64((month + 9) % 12)
        let dayOfYear = (153 * shiftedMonth + 2) / 5 + Int64(day) - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        let seconds = days * 86_400 + Int64(hour) * 3_600 + Int64(minute) * 60 + Int64(second)
        return TimeInterval(seconds)
    }
}
