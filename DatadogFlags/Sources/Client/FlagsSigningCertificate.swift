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
    /// With `checksSetOrder` false, the items of a SET OF can be in any order: webpki does not check that order.
    func parseContent(checksTimes: Bool = true, checksIntegers: Bool = true, checksSetOrder: Bool = true) throws -> FlagsSigningDER {
        try Self.parse(
            bytes, contentStart, end, checksTimes: checksTimes, checksIntegers: checksIntegers, checksSetOrder: checksSetOrder
        )
    }

    /// Parses the content of this node with the rules that webpki applies to a value that it does not read inside: an
    /// INTEGER can be non-minimal and a SET OF can be in any order.
    func parseContentLeniently(checksTimes: Bool = true) throws -> FlagsSigningDER {
        try parseContent(checksTimes: checksTimes, checksIntegers: false, checksSetOrder: false)
    }

    /// With `checksIntegers` false, an INTEGER can have a redundant leading octet. The certificate parse uses it:
    /// webpki and x509-parser accept that in the serial number, and libdd-rc does not read the other INTEGERs of the
    /// TBSCertificate (the version has fixed bytes). With `checksSetOrder` false, the items of a SET OF can be in any
    /// order: webpki does not check the order of the attributes in a name RDN.
    static func parse(
        _ data: Data,
        checksTimes: Bool = true,
        checksIntegers: Bool = true,
        checksSetOrder: Bool = true
    ) throws -> FlagsSigningDER {
        let bytes = [UInt8](data)
        return try parse(
            bytes, 0, bytes.count, checksTimes: checksTimes, checksIntegers: checksIntegers, checksSetOrder: checksSetOrder
        )
    }

    /// Parses exactly one element from `bytes[from..<to]`. Node indexes refer to `bytes`.
    static func parse(
        _ bytes: [UInt8],
        _ from: Int,
        _ to: Int,
        checksTimes: Bool = true,
        checksIntegers: Bool = true,
        checksSetOrder: Bool = true
    ) throws -> FlagsSigningDER {
        guard from >= 0, from < to, to <= bytes.count, to - from <= maximumSize else {
            throw FlagsSigningRuleFailure(.certificateEncoding)
        }
        var parser = Parser(
            bytes: bytes, offset: from, checksTimes: checksTimes, checksIntegers: checksIntegers, checksSetOrder: checksSetOrder
        )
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
        let checksSetOrder: Bool

        init(bytes: [UInt8], offset: Int, checksTimes: Bool, checksIntegers: Bool, checksSetOrder: Bool) {
            self.bytes = bytes
            self.offset = offset
            self.checksTimes = checksTimes
            self.checksIntegers = checksIntegers
            self.checksSetOrder = checksSetOrder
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
                if tag == 49 && checksSetOrder {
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
    /// The entries of the subjectAltName, not decoded. `nil` when the certificate has no SAN. webpki decodes them
    /// only when it needs them: for the name constraints of an issuer above, and for the leaf site host.
    private(set) var subjectAltNames: [FlagsSigningDER]?
    /// The nameConstraints of an issuer. `nil` when absent.
    private(set) var nameConstraints: NameConstraints?

    /// A GeneralName as webpki reads it. webpki reads the content of a dNSName and of an iPAddress only.
    enum GeneralName: Equatable {
        /// In ASCII lowercase, not checked: webpki checks a name only when it compares it.
        case dnsName(String)
        case directoryName
        case ipAddress(Data)
        case uniformResourceIdentifier
        /// otherName, rfc822Name, x400Address, ediPartyName or registeredID, by tag number.
        case unsupported(UInt8)

        /// An unknown tag is a reject, as in webpki (`BadDer`).
        init(_ node: FlagsSigningDER) throws {
            switch node.tag {
            case 0x82: self = .dnsName(String(decoding: node.content.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self))
            case 0xA4: self = .directoryName
            case 0x87: self = .ipAddress(node.content)
            case 0x86: self = .uniformResourceIdentifier
            case 0xA0, 0x81, 0xA3, 0xA5, 0x88: self = .unsupported(node.tag & 0x1F)
            default: throw FlagsSigningRuleFailure(.nameConstraints)
            }
        }
    }

    /// The nameConstraints of an issuer, as webpki applies them. `nil` when the field is absent. A subtree constrains
    /// only the names of its own type.
    struct NameConstraints {
        let permitted: [GeneralName]?
        let excluded: [GeneralName]?

        /// True if a permitted or excluded subtree is a dNSName. webpki then checks every leaf dNSName entry.
        var hasDNSSubtree: Bool {
            ((permitted ?? []) + (excluded ?? [])).contains {
                if case .dnsName = $0 {
                    return true
                }
                return false
            }
        }

        /// webpki `check_presented_id_conforms_to_constraints`: when the permitted subtrees have a name of the type of
        /// `name`, one of them has `name`. No excluded subtree has `name`. A directoryName or URI subtree has every
        /// name of its type, and a permitted one has none. A subtree of an unsupported type rejects every name of
        /// that type. A malformed name or subtree is a reject.
        func permits(_ name: GeneralName) -> Bool {
            for (subtrees, isExcluded) in [(permitted, false), (excluded, true)] {
                guard let subtrees else {
                    continue
                }
                var matched = false, mismatched = false
                for subtree in subtrees {
                    let inside: Bool?
                    switch (name, subtree) {
                    case let (.dnsName(name), .dnsName(subtree)):
                        inside = FlagsSigningCertificate.isInside(name, subtree: subtree, excluded: isExcluded)
                    case let (.ipAddress(address), .ipAddress(range)):
                        inside = FlagsSigningCertificate.isInside(address, range: range)
                    case (.directoryName, .directoryName), (.uniformResourceIdentifier, .uniformResourceIdentifier):
                        inside = isExcluded
                    case let (.unsupported(type), .unsupported(subtreeType)) where type == subtreeType:
                        return false
                    default:
                        continue
                    }
                    guard let inside, !(isExcluded && inside) else {
                        return false
                    }
                    if !isExcluded {
                        matched = matched || inside
                        mismatched = mismatched || !inside
                    }
                }
                if mismatched && !matched {
                    return false
                }
            }
            return true
        }
    }

    private static let signatureAlgorithm: [UInt8] = [48, 10, 6, 8, 42, 134, 72, 206, 61, 4, 3, 2]
    private static let publicKeyAlgorithm: [UInt8] = [
        48, 19, 6, 7, 42, 134, 72, 206, 61, 2, 1, 6, 8, 42, 134, 72, 206, 61, 3, 1, 7
    ]
    private static let version3: [UInt8] = [160, 3, 2, 1, 2]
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
    private static let crlDistributionPointsID: UInt8 = 31
    private static let authorityKeyIdentifierID: UInt8 = 35
    private static let extendedKeyUsageID: UInt8 = 37
    /// policyMappings, policyConstraints and inhibitAnyPolicy: a reject when critical. webpki ignores them otherwise.
    private static let rejectedIDs: [UInt8] = [33, 36, 54]
    /// The extensions that webpki reads, so they may be critical. A critical SKI or AKI is a reject, as in webpki.
    private static let understoodIDs: [UInt8] = [15, 17, 19, 30, 31, 37]
    /// The id-ce extensions whose value libdd-rc reads (webpki and rc-crypto), with the timestamp list. The AKI is
    /// not in it: libdd-rc reads only its start.
    private static let readIDs: [UInt8] = [14, 15, 17, 19, 30, 31, 37]
    /// The signed certificate timestamp list 1.3.6.1.4.1.11129.2.4.2, OID content bytes. webpki reads it, so it may
    /// be critical. Its value is an OCTET STRING.
    private static let timestampListOID: [UInt8] = [43, 6, 1, 4, 1, 214, 121, 2, 4, 2]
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
    /// jiff `Timestamp::MAX` (9999-12-30T22:00:00Z). libdd-rc rejects a later Validity time in a sent certificate.
    static let maximumTime: TimeInterval = 253_402_207_200

    /// The encoding rules (`certificate-size`, `certificate-encoding`): one X.509 v3 certificate with
    /// `ecdsa-with-SHA256`, a P-256 key with an uncompressed point, and extensions. With `anchor`, the times are not
    /// checked and the validity is not read: webpki does not check the validity of a trust anchor.
    init(der: Data, anchor: Bool = false) throws {
        try signingCheck((1...FlagsSigningDER.maximumSize).contains(der.count), .certificateSize)
        let outer = try FlagsSigningDER.parse(der, checksTimes: !anchor, checksIntegers: false, checksSetOrder: false)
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
            // DER omits the DEFAULT FALSE, but webpki accepts an encoded critical FALSE.
            try signingCheck(parts.count == 2 || parts[1].tag == 1, .certificateEncoding)
            let critical = parts.count == 3 && parts[1].contentEquals([255])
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
            // libdd-rc reads only the start of the AKI (see `authorityKeyIdentifier(_:)`), so its other bytes have
            // no DER rule. It does not read the value of an extension that it does not know. webpki checks only that a
            // cRLDistributionPoints value is one SEQUENCE: the bytes inside it have no DER rule. libdd-rc does not
            // read the time form, an unused INTEGER or the SET OF order inside an extension value. The readers below
            // parse the values they use again, with their own rules.
            if item.id == Self.crlDistributionPointsID {
                let value = [UInt8](item.value.content)
                try signingCheck(
                    value.first == 48 && Self.header(value, offset: 0, limit: value.count)?.end == value.count,
                    .certificateEncoding
                )
            } else if item.id.map(Self.readIDs.contains) ?? (item.oid == Self.timestampListOID) {
                let value = try item.value.parseContentLeniently(checksTimes: false)
                try signingCheck(Self.hasValueType(of: item, value.tag, role), .certificateEncoding)
            }
            // webpki ignores a policy extension that is not critical. It does not check the extensions of the pinned
            // root (a trust anchor).
            if role != .anchor {
                try signingCheck(!item.critical || !(item.id.map(Self.rejectedIDs.contains) ?? false), .unsupportedConstraint)
                try signingCheck(
                    !item.critical || (item.id.map(Self.understoodIDs.contains) ?? false) || item.oid == Self.timestampListOID,
                    .criticalExtension
                )
            }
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
        if let san = values[Self.subjectAltNameID] {
            subjectAltNames = try san.value.parseContentLeniently().children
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
                let decoded = try Self.basicConstraints(basic.value, .leafBasicConstraints)
                // webpki reads a path length as one byte, also for the leaf.
                try signingCheck(!decoded.isCA && (decoded.pathLength ?? 0) <= Self.maximumPathLength, .leafBasicConstraints)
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
    /// has an SKI and an AKI keyIdentifier of 16 to 64 bytes. Other certificates are ignored.
    ///
    /// The cache takes the certificates that the libdd-rc parser (x509-parser and rc-crypto `Certificate::from_der`)
    /// accepts, so a later one replaces an earlier one with the same SKI. webpki applies the other rules only on the
    /// path. So this reads only what that parser checks, and strict DER (an SDK rule): the serial length, each
    /// extension at most once, a keyUsage BIT STRING and a GeneralizedTime notAfter of at most `maximumTime`. It
    /// throws when the certificate fails these checks: libdd-rc then does not cache it.
    static func cacheIdentifier(der: Data) throws -> Data? {
        try signingCheck((1...FlagsSigningDER.maximumSize).contains(der.count), .certificateSize)
        let outer = try FlagsSigningDER.parse(der, checksTimes: false, checksIntegers: false, checksSetOrder: false)
        let fields = outer.children.first?.children ?? []
        let offset = fields.first?.tag == 160 ? 1 : 0
        try signingCheck(outer.tag == 48 && outer.children.count == 3 && fields.count > offset + 3, .certificateEncoding)
        try signingCheck(fields[offset].tag == 2 && isValidSerial(fields[offset].content), .certificateSerial)
        let validity = fields[offset + 3]
        if validity.tag == 48 && validity.children.count == 2 && validity.children[1].tag == 24 {
            // jiff, which libdd-rc uses, cannot hold a later time (`InvalidDer::InvalidTimestamp`). A time that does
            // not decode is not checked here.
            let notAfter = try? date(validity.children[1])
            try signingCheck(notAfter.map { $0 <= maximumTime } ?? true, .certificateEncoding)
        }
        guard let list = fields.last, list.tag == 163, list.children.count == 1 else {
            return nil
        }
        var extensions: [[UInt8]: FlagsSigningDER] = [:]
        for item in list.children[0].children {
            let parts = item.children
            try signingCheck(item.tag == 48 && parts.count >= 2 && parts[0].tag == 6 && parts[parts.count - 1].tag == 4, .certificateEncoding)
            let oid = [UInt8](parts[0].content)
            try signingCheck(extensions.updateValue(parts[parts.count - 1], forKey: oid) == nil, .certificateEncoding)
        }
        if let usage = extensions[[85, 29, keyUsageID]] {
            try signingCheck((try? usage.parseContent())?.tag == 3, .certificateEncoding)
        }
        guard let ski = extensions[[85, 29, subjectKeyIdentifierID]], let aki = extensions[[85, 29, authorityKeyIdentifierID]],
            let node = try? ski.parseContent(), node.tag == 4, keyIdentifierCounts.contains(node.contentCount),
            let identifier = authorityKeyIdentifier([UInt8](aki.content)), keyIdentifierCounts.contains(identifier.count)
        else {
            return nil
        }
        return node.content
    }

    /// The value type that webpki and x509-parser require: a SEQUENCE for a SAN, basicConstraints, nameConstraints,
    /// cRLDistributionPoints or EKU, a BIT STRING for a keyUsage, an OCTET STRING for a timestamp list. The leaf
    /// nameConstraints and the issuer SAN have no other rule. The readers below check the other values.
    private static func hasValueType(of item: Extension, _ tag: UInt8, _ role: Role) -> Bool {
        switch item.id {
        case keyUsageID: return tag == 3
        case crlDistributionPointsID: return tag == 48
        case subjectAltNameID: return role == .leaf || tag == 48
        case nameConstraintsID: return role != .leaf || tag == 48
        default: return item.oid != timestampListOID || tag == 4
        }
    }

    /// The GeneralNames of the subjectAltName, decoded as webpki decodes them. An unknown name type throws.
    func generalNames() throws -> [GeneralName] {
        try (subjectAltNames ?? []).map(GeneralName.init)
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

    /// The webpki dNSName constraint (`presented_id_matches_reference_id` for a name constraint), for names in ASCII
    /// lowercase: an empty subtree has every name, `.x` has the names below x, and `x` has x and the names below it.
    /// A wildcard name `*.x` is in a permitted subtree only when every name that it covers is in it. It is in an
    /// excluded subtree when one name that it covers is in it (CVE-2025-61727), for example `*.x` and `a.x`. `nil`
    /// when the name or the subtree is malformed: webpki rejects the chain.
    static func isInside(_ name: String, subtree: String, excluded: Bool = false) -> Bool? {
        guard isDNSName(name), isDNSName(subtree, constraint: true) else {
            return nil
        }
        let nameBytes = Array(name.utf8), subtreeBytes = Array(subtree.utf8)
        var presented = nameBytes[...], reference = subtreeBytes[...]
        if nameBytes.count > subtreeBytes.count {
            if subtreeBytes.isEmpty {
                return true
            }
            if reference.first == 46 {
                presented = presented.dropFirst(nameBytes.count - subtreeBytes.count)
            } else {
                presented = presented.dropFirst(nameBytes.count - subtreeBytes.count - 1)
                guard presented.popFirst() == 46 else {
                    return false
                }
            }
        }
        if excluded && presented.first == 42 {
            // The wildcard label covers one label of the subtree: skip it.
            presented = presented.dropFirst()
            repeat {
                guard reference.popFirst() != nil else {
                    return false
                }
            } while reference.first != 46
        }
        while let byte = presented.popFirst() {
            guard byte == reference.popFirst() else {
                return false
            }
            if presented.isEmpty && byte == 46 {
                return nil
            }
        }
        return reference.isEmpty
    }

    /// The webpki iPAddress constraint (`presented_id_matches_constraint`): a 4-byte address and an 8-byte range (or
    /// 16 and 32 bytes) match when the address is in the range. An address of the other family is not in the range.
    /// `nil` for another length or a mask that is not contiguous: webpki rejects the chain.
    static func isInside(_ address: Data, range: Data) -> Bool? {
        switch (address.count, range.count) {
        case (4, 8), (16, 32): break
        case (4, 32), (16, 8): return false
        default: return nil
        }
        let address = [UInt8](address), range = [UInt8](range)
        var seenZeroBit = false
        for index in address.indices {
            let mask = range[address.count + index]
            guard (~mask).leadingZeroBitCount + mask.trailingZeroBitCount == 8, !(seenZeroBit && mask != 0) else {
                return nil
            }
            seenZeroBit = seenZeroBit || mask != 255
            if (address[index] ^ range[index]) & mask != 0 {
                return false
            }
        }
        return true
    }

    /// A dNSName as webpki reads it: at most 253 ASCII bytes, labels of 1 to 63 letters, digits, hyphens and `_`, with
    /// no hyphen first or last, and a last label that is not only digits. So an empty label, a trailing dot, a space
    /// and a byte above 0x7F are rejects. A leaf SAN entry can start with a `*` label, followed by at least two labels.
    /// A nameConstraints subtree (`constraint`) cannot, but it can be empty (every name) or start with a dot (the
    /// names below it).
    static func isDNSName(_ name: String, constraint: Bool = false) -> Bool {
        var bytes = Array(name.utf8)
        guard bytes.count <= maximumDNSNameCount, bytes.allSatisfy({ $0 < 128 }) else {
            return false
        }
        var minimumLabels = 1
        if constraint {
            if bytes.isEmpty {
                return true
            }
            if bytes.first == 46 {
                bytes.removeFirst()
            }
        } else if bytes.starts(with: [42, 46]) {
            bytes.removeFirst(2)
            minimumLabels = 2
        }
        let labels = bytes.split(separator: 46, omittingEmptySubsequences: false)
        guard labels.count >= minimumLabels, labels.last?.allSatisfy({ (48...57).contains($0) }) == false else {
            return false
        }
        return labels.allSatisfy { label in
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
        var isCA = false
        if fields.first?.tag == 1 {
            // DER omits the DEFAULT FALSE, but webpki accepts an encoded cA FALSE.
            isCA = fields.removeFirst().contentEquals([255])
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

    /// SubjectAltName ::= GeneralNames, SEQUENCE SIZE (1..MAX) OF GeneralName (`leaf-san`). Returns the dNSName
    /// entries with the webpki DNS syntax, in ASCII lowercase. webpki skips a malformed dNSName entry, except under a
    /// dNSName subtree (see `FlagsSigningChainVerifier.checkChain`). Other name types are allowed and not read.
    private static func dnsNames(_ san: Extension) throws -> [String] {
        let sequence = try san.value.parseContentLeniently()
        try signingCheck(sequence.tag == 48 && !sequence.children.isEmpty, .leafSAN)
        return sequence.children.filter { $0.tag == dnsNameTag }.compactMap { try? dnsName($0.content, .leafSAN) }
    }

    /// NameConstraints ::= SEQUENCE { permittedSubtrees [0] GeneralSubtrees OPTIONAL, excludedSubtrees [1] ... },
    /// critical or not, as webpki reads it: `[0]` at most once and first, `[1]` at most once, and nothing else. Each
    /// GeneralSubtree has a base and no minimum or maximum (`name-constraints`). A dNSName base has the subtree syntax
    /// of `isDNSName(_:constraint:)`. webpki compares a base of another type only with a name of that type.
    private static func nameConstraints(_ constraints: Extension) throws -> NameConstraints {
        // webpki does not read inside an otherName or a directoryName base, so an INTEGER there can be non-minimal and
        // a SET OF can be in any order.
        let sequence = try constraints.value.parseContentLeniently()
        var parts = sequence.children[...]
        func subtrees(_ tag: UInt8) throws -> [GeneralName]? {
            guard parts.first?.tag == tag, let part = parts.popFirst() else {
                return nil
            }
            return try part.children.map { subtree in
                try signingCheck(subtree.tag == 48 && subtree.children.count == 1, .nameConstraints)
                let base = try GeneralName(subtree.children[0])
                if case .dnsName = base {
                    _ = try dnsName(subtree.children[0].content, .nameConstraints, constraint: true)
                }
                return base
            }
        }
        let permitted = try subtrees(permittedSubtreesTag), excluded = try subtrees(excludedSubtreesTag)
        try signingCheck(sequence.tag == 48 && parts.isEmpty, .nameConstraints)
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
