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
    case revokedCertificate = "revoked-certificate"
    /// `required` only: the stored client state (the leaf floor and the high-water mark) cannot be read.
    case unavailableClientState = "unavailable-client-state"

    /// The reason code of a signing error, or `nil` for another error.
    static func reason(of error: Error) -> FlagsSigningError? {
        (error as? FlagsSigningError) ?? (error as? FlagsSigningRuleFailure)?.reason
    }
}

/// The rule codes of the chain verifier, in the check order. The raw values are the rule codes of the
/// feature-flags-v1 corpus (ffe-system-test-data `response-signing/rc-detached/feature-flags-v1/README.md`), as on
/// Android and the browser.
internal enum FlagsSigningRule: String {
    case chainCount = "chain-count"
    case certificateSize = "certificate-size"
    case certificateEncoding = "certificate-encoding"
    case unsupportedConstraint = "unsupported-constraint"
    case criticalExtension = "critical-extension"
    case keyIdentifier = "key-identifier"
    case nameConstraints = "name-constraints"
    case leafSAN = "leaf-san"
    case leafBasicConstraints = "leaf-basic-constraints"
    case leafEKU = "leaf-eku"
    case intermediateBasicConstraints = "intermediate-basic-constraints"
    case intermediatePathLength = "intermediate-path-length"
    case intermediateEKU = "intermediate-eku"
    case rootEKU = "root-eku"
    case chainLink = "chain-link"
    case chainRoot = "chain-root"
    case chainName = "chain-name"
    case nameConstraintsPermitted = "name-constraints-permitted"
    case leafSiteHost = "leaf-site-host"
    case leafLifetime = "leaf-lifetime"
    case certificateTime = "certificate-time"
    case certificateSerial = "certificate-serial"
    /// SDK only: the endpoint has no environment.
    case unsupportedSite = "unsupported-site"
    /// SDK only: the environment has no pinned root.
    case missingAnchor = "missing-anchor"

    /// The reason code of the rule (the `sdk_reason` table of `response-signing/v1/README.md`).
    var reason: FlagsSigningError {
        switch self {
        case .chainCount, .certificateSize: return .invalidProof
        case .certificateTime: return .expiredProof
        case .unsupportedSite: return .unsupportedSite
        case .missingAnchor: return .missingAnchor
        default: return .invalidCertificate
        }
    }
}

/// A chain rejection: the rule code of the first rule that failed, and its reason code.
internal struct FlagsSigningRuleFailure: Error, Equatable {
    let rule: FlagsSigningRule

    var reason: FlagsSigningError { rule.reason }

    init(_ rule: FlagsSigningRule) {
        self.rule = rule
    }
}

/// Throws the failure of `rule` when `condition` is false.
internal func signingCheck(_ condition: Bool, _ rule: FlagsSigningRule) throws {
    guard condition else {
        throw FlagsSigningRuleFailure(rule)
    }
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

    /// Parses the content of this node as exactly one element. With `checksTimes` false, a UTCTime or
    /// GeneralizedTime is not checked: libdd-rc does not read the time form inside an extension value. With
    /// `checksIntegers` false, an INTEGER can be non-minimal: libdd-rc does not read an INTEGER that it does not use.
    func parseContent(checksTimes: Bool = true, checksIntegers: Bool = true) throws -> FlagsSigningDER {
        try Self.parse(bytes, contentStart, end, checksTimes: checksTimes, checksIntegers: checksIntegers)
    }

    /// With `checksIntegers` false, an INTEGER can have a redundant leading octet. The certificate parse uses it:
    /// webpki and x509-parser accept that in the serial number, and libdd-rc does not read the other INTEGERs of the
    /// TBSCertificate (the version has fixed bytes).
    static func parse(_ data: Data, checksTimes: Bool = true, checksIntegers: Bool = true) throws -> FlagsSigningDER {
        let bytes = [UInt8](data)
        return try parse(bytes, 0, bytes.count, checksTimes: checksTimes, checksIntegers: checksIntegers)
    }

    /// Parses exactly one element from `bytes[from..<to]`. Node indexes refer to `bytes`.
    static func parse(
        _ bytes: [UInt8],
        _ from: Int,
        _ to: Int,
        checksTimes: Bool = true,
        checksIntegers: Bool = true
    ) throws -> FlagsSigningDER {
        guard from >= 0, from < to, to <= bytes.count, to - from <= maximumSize else {
            throw FlagsSigningRuleFailure(.certificateEncoding)
        }
        var parser = Parser(bytes: bytes, offset: from, checksTimes: checksTimes, checksIntegers: checksIntegers)
        let result = try parser.read(limit: to, depth: 0)
        guard parser.offset == to else {
            throw FlagsSigningRuleFailure(.certificateEncoding)
        }
        return result
    }

    private struct Parser {
        let bytes: [UInt8]
        var offset: Int
        var nodes = 0
        let checksTimes: Bool
        let checksIntegers: Bool

        init(bytes: [UInt8], offset: Int, checksTimes: Bool, checksIntegers: Bool) {
            self.bytes = bytes
            self.offset = offset
            self.checksTimes = checksTimes
            self.checksIntegers = checksIntegers
        }

        mutating func read(limit: Int, depth: Int) throws -> FlagsSigningDER {
            // `limit - offset` never overflows: 0 <= offset <= limit <= bytes.count.
            guard depth <= FlagsSigningDER.maximumDepth, nodes < FlagsSigningDER.maximumNodes, limit - offset >= 2 else {
                throw FlagsSigningRuleFailure(.certificateEncoding)
            }
            nodes += 1
            let beginning = offset
            let tag = bytes[offset]
            let first = bytes[offset + 1]
            offset += 2
            guard tag & 31 != 31 else {
                throw FlagsSigningRuleFailure(.certificateEncoding)
            }
            var length = UInt32(first)
            if first & 128 != 0 {
                // Long form: 1 to 3 length bytes, no leading zero, and a value of at least 128.
                let count = Int(first & 127)
                guard count >= 1, count <= 3, limit - offset >= count, bytes[offset] != 0 else {
                    throw FlagsSigningRuleFailure(.certificateEncoding)
                }
                length = 0
                for _ in 0..<count {
                    // At most 3 bytes, so the value stays below 2^24.
                    length = length << 8 | UInt32(bytes[offset])
                    offset += 1
                }
                guard length >= 128 else {
                    throw FlagsSigningRuleFailure(.certificateEncoding)
                }
            }
            // Compare before the addition, so the end index cannot overflow.
            guard length <= UInt32(limit - offset) else {
                throw FlagsSigningRuleFailure(.certificateEncoding)
            }
            let start = offset
            let end = start + Int(length)
            var children: [FlagsSigningDER] = []
            if tag & 32 != 0 {
                guard tag & 192 != 0 || tag == 48 || tag == 49 else {
                    throw FlagsSigningRuleFailure(.certificateEncoding)
                }
                while offset < end {
                    children.append(try read(limit: end, depth: depth + 1))
                }
                if tag == 49 {
                    var index = 1
                    while index < children.count {
                        let previous = children[index - 1], current = children[index]
                        guard !FlagsSigningDER.precedes(bytes, current.start, current.end, previous.start, previous.end) else {
                            throw FlagsSigningRuleFailure(.certificateEncoding)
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
                    throw FlagsSigningRuleFailure(.certificateEncoding)
                }
            case 2:
                guard length > 0 else {
                    throw FlagsSigningRuleFailure(.certificateEncoding)
                }
                if length > 1 && checksIntegers {
                    guard !(bytes[start] == 0 && bytes[start + 1] & 128 == 0),
                        !(bytes[start] == 255 && bytes[start + 1] & 128 != 0)
                    else {
                        throw FlagsSigningRuleFailure(.certificateEncoding)
                    }
                }
            case 3:
                // `bytes[start] <= 7` is checked first, so the shift stays inside a UInt8.
                guard length > 0, bytes[start] <= 7, length > 1 || bytes[start] == 0,
                    bytes[end - 1] & ((UInt8(1) << bytes[start]) &- 1) == 0
                else {
                    throw FlagsSigningRuleFailure(.certificateEncoding)
                }
            case 5:
                guard length == 0 else {
                    throw FlagsSigningRuleFailure(.certificateEncoding)
                }
            case 23, 24:
                // Every UTCTime and GeneralizedTime of the parsed value must be valid, not only the Validity dates.
                if checksTimes {
                    _ = try FlagsSigningCertificate.time(tag: tag, bytes: bytes, start: start, end: end)
                }
            case 6:
                guard length > 0, bytes[end - 1] & 128 == 0 else {
                    throw FlagsSigningRuleFailure(.certificateEncoding)
                }
                var index = start
                while index < end {
                    if bytes[index] == 128 && (index == start || bytes[index - 1] & 128 == 0) {
                        throw FlagsSigningRuleFailure(.certificateEncoding)
                    }
                    index += 1
                }
            default: break
            }
        }
    }
}

/// One certificate of the chain. `init(der:)` applies the encoding rules. `checkProfile(_:index:)` applies the
/// extension and role rules later, after every certificate of the chain passes the encoding rules.
internal struct FlagsSigningCertificate {
    enum Role { case leaf, intermediate, anchor }

    /// An extension: the OID content bytes, the critical flag and the OCTET STRING value node.
    struct Extension {
        let oid: [UInt8]
        let critical: Bool
        let value: FlagsSigningDER

        /// The id-ce number (2.5.29.x), or `nil` for another OID.
        var id: UInt8? { oid.count == 3 && oid[0] == 85 && oid[1] == 29 ? oid[2] : nil }
    }

    let tbs: Data
    let signature: Data
    /// The serial INTEGER content. The serial rule runs after the chain rules (`certificate-serial`).
    let serial: Data
    /// The uncompressed P-256 point.
    let publicKey: Data
    /// The DER of the SubjectPublicKeyInfo, the input of the anchor id.
    let subjectPublicKeyInfo: Data
    let subject: Data
    let issuer: Data
    let notBefore: TimeInterval
    let notAfter: TimeInterval
    let extensions: [Extension]

    // The fields that `checkProfile(_:index:)` decodes.
    private(set) var subjectKeyID: Data?
    private(set) var authorityKeyID: Data?
    /// The basicConstraints pathLenConstraint of an issuer. `Int.max` for a value above `maximumPathLength`.
    private(set) var pathLength: Int?
    /// The leaf SAN dNSName entries, in ASCII lowercase. Empty for an issuer.
    private(set) var dnsNames: [String] = []
    /// The dNSName subtrees of the nameConstraints of an issuer, in ASCII lowercase. `nil` when absent.
    private(set) var nameConstraints: NameConstraints?

    /// The dNSName subtrees of a nameConstraints, as webpki reads it. `permitted` is `nil` when there is no permitted
    /// dNSName subtree. A subtree of another name type does not constrain a DNS name.
    struct NameConstraints {
        let permitted: [String]?
        let excluded: [String]

        /// RFC 5280 section 4.2.1.10: the name is inside one of the permitted subtrees, and in no excluded subtree.
        func permits(_ name: String) -> Bool {
            (permitted.map { $0.contains { FlagsSigningCertificate.isInside(name, subtree: $0) } } ?? true)
                && !excluded.contains { FlagsSigningCertificate.isInside(name, subtree: $0) }
        }
    }

    private static let signatureAlgorithm: [UInt8] = [48, 10, 6, 8, 42, 134, 72, 206, 61, 4, 3, 2]
    private static let publicKeyAlgorithm: [UInt8] = [
        48, 19, 6, 7, 42, 134, 72, 206, 61, 2, 1, 6, 8, 42, 134, 72, 206, 61, 3, 1, 7
    ]
    private static let version3: [UInt8] = [160, 3, 2, 1, 2]
    private static let booleanTrue: [UInt8] = [1, 1, 255]
    /// anyExtendedKeyUsage 2.5.29.37.0, OID content bytes.
    static let anyExtendedKeyUsage = Data([85, 29, 37, 0])
    /// id-kp-codeSigning 1.3.6.1.5.5.7.3.3, OID content bytes. The RC certificate profile leaf EKU.
    static let codeSigningUsage = Data([43, 6, 1, 5, 5, 7, 3, 3])

    // id-ce extension numbers (2.5.29.x).
    private static let subjectKeyIdentifierID: UInt8 = 14
    private static let subjectAltNameID: UInt8 = 17
    private static let basicConstraintsID: UInt8 = 19
    private static let nameConstraintsID: UInt8 = 30
    private static let authorityKeyIdentifierID: UInt8 = 35
    private static let extendedKeyUsageID: UInt8 = 37
    /// policyMappings, policyConstraints and inhibitAnyPolicy: a reject when critical. webpki ignores them otherwise.
    private static let rejectedIDs: [UInt8] = [33, 36, 54]
    /// The extensions that may be critical.
    private static let understoodIDs: [UInt8] = [19, 15, 37, 14, 35, 17, 30]
    /// GeneralName `[2] dNSName`, implicit IA5String.
    private static let dnsNameTag: UInt8 = 0x82
    /// AuthorityKeyIdentifier `[0] keyIdentifier`.
    private static let keyIdentifierTag: UInt8 = 0x80
    /// NameConstraints `[0] permittedSubtrees` and `[1] excludedSubtrees`.
    private static let permittedSubtreesTag: UInt8 = 0xA0
    private static let excludedSubtreesTag: UInt8 = 0xA1

    static let minimumKeyIdentifierCount = 16
    static let maximumKeyIdentifierCount = 64
    private static let keyIdentifierCounts = minimumKeyIdentifierCount...maximumKeyIdentifierCount
    /// The largest pathLenConstraint. webpki reads it as one byte.
    static let maximumPathLength = 255
    static let maximumSerialCount = 20

    /// The encoding rules (`certificate-size`, `certificate-encoding`): one X.509 v3 certificate with
    /// `ecdsa-with-SHA256`, a P-256 key with an uncompressed point, and extensions. With `anchor`, the times are not
    /// checked and the validity is not read: webpki does not check the validity of a trust anchor.
    init(der: Data, anchor: Bool = false) throws {
        try signingCheck((1...FlagsSigningDER.maximumSize).contains(der.count), .certificateSize)
        let outer = try FlagsSigningDER.parse(der, checksTimes: !anchor, checksIntegers: false)
        try signingCheck(outer.tag == 48 && outer.children.count == 3, .certificateEncoding)
        let body = outer.children[0]
        let fields = body.children
        try signingCheck(
            body.tag == 48 && fields.count == 8 && fields[0].rawEquals(Self.version3) && fields[1].tag == 2,
            .certificateEncoding
        )
        let signatureBits = outer.children[2]
        try signingCheck(
            fields[2].rawEquals(Self.signatureAlgorithm) && outer.children[1].rawEquals(Self.signatureAlgorithm)
                && signatureBits.tag == 3 && signatureBits.firstContentByte == 0,
            .certificateEncoding
        )
        try Self.validateName(fields[3])
        try Self.validateName(fields[5])
        let validity = fields[4]
        try signingCheck(validity.tag == 48 && validity.children.count == 2, .certificateEncoding)
        if anchor {
            notBefore = -.infinity
            notAfter = .infinity
        } else {
            notBefore = try Self.date(validity.children[0])
            notAfter = try Self.date(validity.children[1])
            try signingCheck(notBefore <= notAfter, .certificateEncoding)
        }
        let spki = fields[6]
        try signingCheck(
            spki.tag == 48 && spki.children.count == 2 && spki.children[0].rawEquals(Self.publicKeyAlgorithm),
            .certificateEncoding
        )
        let key = spki.children[1]
        let bytes = outer.bytes
        try signingCheck(
            key.tag == 3 && key.contentCount == 66 && key.firstContentByte == 0 && bytes[key.contentStart + 1] == 4,
            .certificateEncoding
        )
        let list = fields[7]
        try signingCheck(list.tag == 163 && list.children.count == 1 && list.children[0].tag == 48, .certificateEncoding)
        extensions = try list.children[0].children.map { item in
            let parts = item.children
            try signingCheck(
                item.tag == 48 && (parts.count == 2 || parts.count == 3) && parts[0].tag == 6 && parts[parts.count - 1].tag == 4,
                .certificateEncoding
            )
            // DER omits the DEFAULT FALSE, so an encoded critical flag must be TRUE.
            let critical = parts.count == 3
            try signingCheck(!critical || parts[1].rawEquals(Self.booleanTrue), .certificateEncoding)
            return Extension(oid: [UInt8](parts[0].content), critical: critical, value: parts[parts.count - 1])
        }
        tbs = body.raw
        signature = Data(bytes[(signatureBits.contentStart + 1)..<signatureBits.end])
        serial = fields[1].content
        publicKey = Data(bytes[(key.contentStart + 1)..<key.end])
        subjectPublicKeyInfo = spki.raw
        issuer = fields[3].raw
        subject = fields[5].raw
    }

    /// A certificate that passes the encoding rules and the profile of `role`.
    init(der: Data, role: Role, index: Int = 0) throws {
        try self.init(der: der, anchor: role == .anchor)
        try checkProfile(role, index: index)
    }

    /// The extension and role rules, in the corpus check order: the extensions, the key identifier encoding,
    /// nameConstraints, the leaf SAN, the role rules, then the required key identifiers. They follow libdd-rc.
    /// `index` is the index of an intermediate (index 0 issued the leaf), or the number of intermediates for the root.
    // swiftlint:disable:next cyclomatic_complexity
    mutating func checkProfile(_ role: Role, index: Int) throws {
        var values: [UInt8: Extension] = [:]
        var seen: [[UInt8]] = []
        for item in extensions {
            try signingCheck(!seen.contains(item.oid), .certificateEncoding)
            seen.append(item.oid)
            // Extension values are DER. libdd-rc reads only the start of the AKI (see `authorityKeyIdentifier(_:)`),
            // so its other bytes have no DER rule. It does not read the time form or an unused INTEGER inside an
            // extension value. The readers below parse the values they use again, with every rule.
            if item.id != Self.authorityKeyIdentifierID {
                _ = try item.value.parseContent(checksTimes: false, checksIntegers: false)
            }
            try signingCheck(!item.critical || !(item.id.map(Self.rejectedIDs.contains) ?? false), .unsupportedConstraint)
            try signingCheck(!item.critical || (item.id.map(Self.understoodIDs.contains) ?? false), .criticalExtension)
            if let id = item.id {
                values[id] = item
            }
        }
        if let ski = values[Self.subjectKeyIdentifierID] {
            let node = try ski.value.parseContent()
            try signingCheck(node.tag == 4 && Self.keyIdentifierCounts.contains(node.contentCount), .keyIdentifier)
            subjectKeyID = node.content
        }
        if let aki = values[Self.authorityKeyIdentifierID] {
            let identifier = Self.authorityKeyIdentifier([UInt8](aki.value.content))
            try signingCheck(identifier.map { Self.keyIdentifierCounts.contains($0.count) } == true, .keyIdentifier)
            authorityKeyID = identifier
        }
        // libdd-rc applies the nameConstraints of each intermediate and of the pinned root, critical or not. It does
        // not apply those of the leaf.
        if let constraints = values[Self.nameConstraintsID], role != .leaf {
            nameConstraints = try Self.nameConstraints(constraints)
        }
        if role == .leaf {
            guard let san = values[Self.subjectAltNameID] else {
                throw FlagsSigningRuleFailure(.leafSAN)
            }
            dnsNames = try Self.dnsNames(san)
        }
        let usageRule: FlagsSigningRule = role == .leaf ? .leafEKU : (role == .intermediate ? .intermediateEKU : .rootEKU)
        let purposes = try values[Self.extendedKeyUsageID].map { try Self.extendedKeyUsages($0.value, usageRule) }
        switch role {
        case .leaf:
            // basicConstraints is optional on the leaf. When present, critical or not: cA FALSE. libdd-rc does not
            // check the keyUsage of the leaf.
            if let basic = values[Self.basicConstraintsID] {
                try signingCheck(!(try Self.basicConstraints(basic.value, .leafBasicConstraints).isCA), .leafBasicConstraints)
            }
            // Optional. When present, it contains codeSigning (libdd-rc and webpki `required_if_present(codeSigning)`).
            // Other OIDs are allowed. anyExtendedKeyUsage alone is a reject.
            try signingCheck(purposes.map { $0.contains(Self.codeSigningUsage) } ?? true, .leafEKU)
        case .intermediate:
            // libdd-rc accepts a basicConstraints that is not critical, and no path length. It does not check the
            // keyUsage.
            guard let basic = values[Self.basicConstraintsID] else {
                throw FlagsSigningRuleFailure(.intermediateBasicConstraints)
            }
            let decoded = try Self.basicConstraints(basic.value, .intermediateBasicConstraints)
            try signingCheck(decoded.isCA, .intermediateBasicConstraints)
            // The path length is a lower bound: intermediate `index` has at least `index` CAs below it.
            try signingCheck(decoded.pathLength.map { (index...Self.maximumPathLength).contains($0) } ?? true, .intermediatePathLength)
            // Optional. When present, it contains codeSigning, as for the leaf.
            try signingCheck(purposes.map { $0.contains(Self.codeSigningUsage) } ?? true, .intermediateEKU)
            pathLength = decoded.pathLength
        case .anchor:
            // libdd-rc does not check the basicConstraints or the EKU of the pinned root.
            break
        }
        // Every certificate, the pinned root included, has an SKI and an AKI keyIdentifier, as libdd-rc requires.
        try signingCheck(subjectKeyID != nil && authorityKeyID != nil, .keyIdentifier)
    }

    /// The AKI keyIdentifier as libdd-rc reads it (x509-parser): a SEQUENCE that starts with `[0]`. libdd-rc ignores
    /// the fields and bytes after `[0]` (authorityCertIssuer, authorityCertSerialNumber, other data), so this does not
    /// read them. `nil` when the value is not a SEQUENCE or `[0]` is not its first item.
    static func authorityKeyIdentifier(_ value: [UInt8]) -> Data? {
        guard value.first == 48, let sequence = header(value, offset: 0, limit: value.count),
            sequence.start < value.count, value[sequence.start] == keyIdentifierTag,
            let identifier = header(value, offset: sequence.start, limit: sequence.end)
        else {
            return nil
        }
        return Data(value[identifier.start..<identifier.end])
    }

    /// The content bounds of a minimal DER header at `offset`, inside `limit`, or `nil`.
    private static func header(_ data: [UInt8], offset: Int, limit: Int) -> (start: Int, end: Int)? {
        guard offset + 2 <= limit else {
            return nil
        }
        var length = Int(data[offset + 1])
        var start = offset + 2
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard (1...3).contains(count), start + count <= limit, data[start] != 0 else {
                return nil
            }
            length = data[start..<(start + count)].reduce(0) { $0 << 8 | Int($1) }
            start += count
            guard length >= 128 else {
                return nil
            }
        }
        return start + length <= limit ? (start, start + length) : nil
    }

    /// The SKI under which libdd-rc caches a sent certificate, or `nil`. libdd-rc caches a certificate only when it
    /// has an SKI and an AKI keyIdentifier of 16 to 64 bytes. Other certificates are ignored. A certificate that fails
    /// the encoding rules throws: libdd-rc parses less strictly, caches it, and webpki rejects it on the path.
    static func cacheIdentifier(der: Data) throws -> Data? {
        let certificate = try FlagsSigningCertificate(der: der)
        guard let ski = certificate.extensions.first(where: { $0.id == subjectKeyIdentifierID }),
            let aki = certificate.extensions.first(where: { $0.id == authorityKeyIdentifierID }),
            let node = try? ski.value.parseContent(), node.tag == 4, keyIdentifierCounts.contains(node.contentCount),
            let identifier = authorityKeyIdentifier([UInt8](aki.value.content)), keyIdentifierCounts.contains(identifier.count)
        else {
            return nil
        }
        return node.content
    }

    /// The SKI content of this certificate before the profile rules, or `nil` when it has no SKI. A value that is not
    /// DER is `certificate-encoding`.
    func rawSubjectKeyIdentifier() throws -> Data? {
        guard let ski = extensions.first(where: { $0.id == Self.subjectKeyIdentifierID }) else {
            return nil
        }
        return try ski.value.parseContent().content
    }

    /// True if `serial` has 1 to 20 content octets, as libdd-rc requires. A serial of 0 or a negative serial is
    /// accepted, as in libdd-rc (RFC 5280 section 4.1.2.2 asks certificate users to tolerate them).
    static func isValidSerial(_ serial: Data) -> Bool {
        (1...maximumSerialCount).contains(serial.count)
    }

    /// True if `data` is a DER `Ecdsa-Sig-Value` of a certificate signature: two positive, non-zero INTEGERs of at
    /// most 32 value bytes.
    static func isStrictSignature(_ data: Data) -> Bool {
        guard data.count >= 8, data.count <= 72, let parsed = try? FlagsSigningDER.parse(data),
            parsed.tag == 48, parsed.children.count == 2
        else {
            return false
        }
        return parsed.children.allSatisfy { value in
            guard value.tag == 2, let first = value.firstContentByte else {
                return false
            }
            return first & 128 == 0 && value.contentCount <= (first == 0 ? 33 : 32) && value.content.contains { $0 != 0 }
        }
    }

    /// The webpki dNSName constraint: an empty subtree has every name, `.x` has the names below x, and `x` has x and
    /// the names below it.
    static func isInside(_ name: String, subtree: String) -> Bool {
        if subtree.isEmpty {
            return true
        }
        if subtree.hasPrefix(".") {
            return name.hasSuffix(subtree)
        }
        return name == subtree || name.hasSuffix("." + subtree)
    }

    /// A dNSName as webpki reads it: at most 253 ASCII bytes, labels of 1 to 63 letters, digits, hyphens and `_`, with
    /// no hyphen first or last. So an empty label, a trailing dot, a space and a byte above 0x7F are rejects. A leaf
    /// SAN entry can start with a `*` label. A nameConstraints subtree (`constraint`) cannot, but it can be empty
    /// (every name) or start with a dot (the names below it).
    static func isDNSName(_ name: String, constraint: Bool = false) -> Bool {
        var bytes = Array(name.utf8)
        guard bytes.count <= maximumDNSNameCount, bytes.allSatisfy({ $0 < 128 }) else {
            return false
        }
        if constraint {
            if bytes.isEmpty {
                return true
            }
            if bytes.first == 46 {
                bytes.removeFirst()
            }
        } else if bytes.starts(with: [42, 46]) {
            bytes.removeFirst(2)
        }
        return bytes.split(separator: 46, omittingEmptySubsequences: false).allSatisfy { label in
            guard let first = label.first, let last = label.last, label.count <= maximumDNSLabelCount,
                first != 45, last != 45
            else {
                return false
            }
            return label.allSatisfy {
                (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
            }
        }
    }

    static let maximumDNSNameCount = 253
    static let maximumDNSLabelCount = 63

    // MARK: - Extension values

    /// BasicConstraints ::= SEQUENCE { cA BOOLEAN DEFAULT FALSE, pathLenConstraint INTEGER (0..MAX) OPTIONAL }.
    /// `value` is the OCTET STRING node of the extension. A path length above `maximumPathLength` is `Int.max`, so a
    /// large value never overflows.
    static func basicConstraints(_ value: FlagsSigningDER, _ rule: FlagsSigningRule) throws -> (isCA: Bool, pathLength: Int?) {
        let sequence = try value.parseContent()
        try signingCheck(sequence.tag == 48 && sequence.children.count <= 2, rule)
        var fields = sequence.children[...]
        let isCA = fields.first?.tag == 1
        if isCA {
            // DER omits the DEFAULT FALSE, so an encoded cA must be TRUE.
            try signingCheck(fields.removeFirst().rawEquals(booleanTrue), rule)
        }
        guard let length = fields.first else {
            return (isCA, nil)
        }
        try signingCheck(fields.count == 1 && length.tag == 2 && (length.firstContentByte ?? 128) & 128 == 0, rule)
        let value = length.content.drop { $0 == 0 }
        return (isCA, value.count > 1 ? Int.max : Int(value.first ?? 0))
    }

    /// ExtKeyUsageSyntax ::= SEQUENCE SIZE (1..MAX) OF KeyPurposeId. `value` is the OCTET STRING node of the
    /// extension. Returns the OID content bytes.
    static func extendedKeyUsages(_ value: FlagsSigningDER, _ rule: FlagsSigningRule) throws -> [Data] {
        let sequence = try value.parseContent()
        try signingCheck(sequence.tag == 48 && !sequence.children.isEmpty && sequence.children.allSatisfy { $0.tag == 6 }, rule)
        return sequence.children.map(\.content)
    }

    /// SubjectAltName ::= GeneralNames, SEQUENCE SIZE (1..MAX) OF GeneralName. Each dNSName entry has the webpki DNS
    /// syntax (`leaf-san`). Other name types are allowed and not read. Returns the dNSName entries in ASCII lowercase.
    private static func dnsNames(_ san: Extension) throws -> [String] {
        let sequence = try san.value.parseContent()
        try signingCheck(sequence.tag == 48 && !sequence.children.isEmpty, .leafSAN)
        return try sequence.children.filter { $0.tag == dnsNameTag }.map { try dnsName($0.content, .leafSAN) }
    }

    /// NameConstraints ::= SEQUENCE { permittedSubtrees [0] GeneralSubtrees OPTIONAL, excludedSubtrees [1] ... },
    /// critical or not, as webpki reads it. Each GeneralSubtree has a base and no minimum or maximum. A dNSName base
    /// has the subtree syntax of `isDNSName(_:constraint:)` (`name-constraints`). Other bases are not read.
    private static func nameConstraints(_ constraints: Extension) throws -> NameConstraints {
        let sequence = try constraints.value.parseContent()
        try signingCheck(
            sequence.tag == 48 && sequence.children.allSatisfy { $0.tag == permittedSubtreesTag || $0.tag == excludedSubtreesTag },
            .nameConstraints
        )
        var permitted: [String]?
        var excluded: [String] = []
        for part in sequence.children {
            var names: [String] = []
            for subtree in part.children {
                try signingCheck(subtree.tag == 48 && subtree.children.count == 1, .nameConstraints)
                let base = subtree.children[0]
                if base.tag == dnsNameTag {
                    names.append(try dnsName(base.content, .nameConstraints, constraint: true))
                }
            }
            if part.tag == permittedSubtreesTag {
                if !names.isEmpty {
                    permitted = (permitted ?? []) + names
                }
            } else {
                excluded += names
            }
        }
        return NameConstraints(permitted: permitted, excluded: excluded)
    }

    /// An IA5String with the webpki DNS syntax, in ASCII lowercase for the case-insensitive match.
    private static func dnsName(_ content: Data, _ rule: FlagsSigningRule, constraint: Bool = false) throws -> String {
        try signingCheck(content.allSatisfy { $0 < 128 }, rule)
        let name = String(decoding: content.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
        try signingCheck(isDNSName(name, constraint: constraint), rule)
        return name
    }

    private static func validateName(_ name: FlagsSigningDER) throws {
        try signingCheck(name.tag == 48, .certificateEncoding)
        for set in name.children {
            try signingCheck(set.tag == 49 && !set.children.isEmpty, .certificateEncoding)
            for pair in set.children {
                try signingCheck(pair.tag == 48 && pair.children.count == 2 && pair.children[0].tag == 6, .certificateEncoding)
            }
        }
    }

    private static func date(_ value: FlagsSigningDER) throws -> TimeInterval {
        try time(tag: value.tag, bytes: value.bytes, start: value.contentStart, end: value.end)
    }

    /// Parses a UTCTime (tag 23, YYMMDDHHMMSSZ) or GeneralizedTime (tag 24, YYYYMMDDHHMMSSZ) in the
    /// strict DER `Z` form, as Unix seconds. The calendar is the proleptic Gregorian calendar. The profile rejects
    /// a time before 1970-01-01, so the years are 1970 to 9999.
    /// Integer arithmetic only: no `DateFormatter`, so no locale or calendar state and no allocation.
    static func time(tag: UInt8, content: Data) throws -> TimeInterval {
        let bytes = [UInt8](content)
        return try time(tag: tag, bytes: bytes, start: 0, end: bytes.count)
    }

    static func time(tag: UInt8, bytes: [UInt8], start: Int, end: Int) throws -> TimeInterval {
        let length = end - start
        guard tag == 23 || tag == 24, length == (tag == 23 ? 13 : 15), bytes[end - 1] == 90 else {
            throw FlagsSigningRuleFailure(.certificateEncoding)
        }
        var index = start
        func digits(_ count: Int) throws -> Int32 {
            var value: Int32 = 0
            for _ in 0..<count {
                let c = bytes[index]
                guard c >= 48, c <= 57 else {
                    throw FlagsSigningRuleFailure(.certificateEncoding)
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
            throw FlagsSigningRuleFailure(.certificateEncoding)
        }
        // Days since 1970-01-01 (Howard Hinnant's days_from_civil), in Int64: years 1970 to 9999 fit easily.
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
