/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// A GeneralName (RFC 5280 section 4.2.1.6), reduced to what the rules need.
enum GeneralName: Equatable {
    case dnsName([UInt8])
    case directoryName
    case ipAddress([UInt8])
    case uniformResourceIdentifier
    /// otherName, rfc822Name, x400Address, ediPartyName or registeredID (the tag number).
    case unsupported(UInt8)

    static func parse(_ element: DERElement) throws -> GeneralName {
        switch element.tag {
        case 0x82: return .dnsName(Array(element.value))
        case 0xA4: return .directoryName
        case 0x87: return .ipAddress(Array(element.value))
        case 0x86: return .uniformResourceIdentifier
        case 0xA0, 0x81, 0xA3, 0xA5, 0x88: return .unsupported(element.tag & 0x1F)
        default: throw DERError("unknown GeneralName tag \(element.tag)")
        }
    }
}

struct NameConstraints {
    let permitted: [GeneralName]?
    let excluded: [GeneralName]?
}

struct BasicConstraints {
    let isCA: Bool
    let pathLenConstraint: Int?
}

/// Object identifiers, as DER content bytes.
enum OID {
    static let subjectKeyIdentifier: [UInt8] = [0x55, 0x1D, 0x0E]
    static let keyUsage: [UInt8] = [0x55, 0x1D, 0x0F]
    static let subjectAltName: [UInt8] = [0x55, 0x1D, 0x11]
    static let basicConstraints: [UInt8] = [0x55, 0x1D, 0x13]
    static let nameConstraints: [UInt8] = [0x55, 0x1D, 0x1E]
    static let crlDistributionPoints: [UInt8] = [0x55, 0x1D, 0x1F]
    static let authorityKeyIdentifier: [UInt8] = [0x55, 0x1D, 0x23]
    static let extendedKeyUsage: [UInt8] = [0x55, 0x1D, 0x25]
    /// id-kp-codeSigning, 1.3.6.1.5.5.7.3.3.
    static let codeSigning: [UInt8] = [0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x03]
}

/// A parsed X.509 v3 certificate. The parser is strict. It keeps the raw bytes
/// that the signature checks and the name chaining need.
struct X509Certificate {
    /// libdd-rc `CertId` bounds for the SKI and AKI key identifier.
    static let keyIdentifierLengths = 16...64

    let der: [UInt8]
    /// The full TBSCertificate encoding. The issuer signature covers these bytes.
    let tbsCertificate: [UInt8]
    /// The full AlgorithmIdentifier encoding of the certificate signature.
    let signatureAlgorithm: [UInt8]
    let signature: [UInt8]
    /// The full Name encodings. Name chaining compares these bytes.
    let issuer: [UInt8]
    let subject: [UInt8]
    /// Unix seconds.
    let notBefore: Int64
    let notAfter: Int64
    /// The full SubjectPublicKeyInfo encoding.
    let subjectPublicKeyInfo: [UInt8]
    let subjectKeyIdentifier: [UInt8]
    let authorityKeyIdentifier: [UInt8]
    let basicConstraints: BasicConstraints?
    /// The EKU OIDs, or nil if the extension is absent.
    let extendedKeyUsage: [[UInt8]]?
    /// The SAN entries, or nil if the extension is absent.
    let subjectAltNames: [GeneralName]?
    let nameConstraints: NameConstraints?
    /// The OID of the first critical extension that this verifier does not know.
    let unsupportedCriticalExtension: [UInt8]?

    init(der input: [UInt8]) throws {
        der = input
        var outer = DERReader(bytes: input)
        let certificate = try outer.read(tag: DERTag.sequence)
        try outer.expectEnd()

        var cert = certificate.reader()
        let tbs = try cert.read(tag: DERTag.sequence)
        let outerAlgorithm = try cert.read(tag: DERTag.sequence)
        let signatureValue = try cert.read(tag: DERTag.bitString)
        try cert.expectEnd()
        tbsCertificate = Array(tbs.encoded)
        signatureAlgorithm = Array(outerAlgorithm.encoded)
        signature = Array(try signatureValue.bitStringBytes())

        var t = tbs.reader()
        // Only v3 certificates are accepted (webpki does the same).
        let versionWrapper = try t.read(tag: DERTag.contextConstructed(0))
        var versionReader = versionWrapper.reader()
        let version = try versionReader.read(tag: DERTag.integer).smallUnsignedInteger(max: 255)
        try versionReader.expectEnd()
        guard version == 2 else { throw DERError("certificate is not v3") }

        let serial = try t.read(tag: DERTag.integer)
        guard (1...21).contains(serial.value.count) else { throw DERError("bad serial number length") }

        let innerAlgorithm = try t.read(tag: DERTag.sequence)
        guard innerAlgorithm.encoded.elementsEqual(outerAlgorithm.encoded) else {
            throw DERError("TBS and outer signature algorithms differ")
        }
        issuer = Array(try t.read(tag: DERTag.sequence).encoded)

        var validity = try t.read(tag: DERTag.sequence).reader()
        notBefore = try X509Certificate.parseTime(try validity.read())
        notAfter = try X509Certificate.parseTime(try validity.read())
        try validity.expectEnd()

        subject = Array(try t.read(tag: DERTag.sequence).encoded)
        subjectPublicKeyInfo = Array(try t.read(tag: DERTag.sequence).encoded)

        if t.peekTag() == DERTag.contextPrimitive(1) || t.peekTag() == DERTag.contextPrimitive(2) {
            throw DERError("unique identifiers are not supported")
        }
        let extensionsWrapper = try t.read(tag: DERTag.contextConstructed(3))
        try t.expectEnd()
        var wrapper = extensionsWrapper.reader()
        let extensionsSequence = try wrapper.read(tag: DERTag.sequence)
        try wrapper.expectEnd()

        var seen: [[UInt8]] = []
        var ski: [UInt8]?
        var aki: [UInt8]?
        var bc: BasicConstraints?
        var eku: [[UInt8]]?
        var san: [GeneralName]?
        var nc: NameConstraints?
        var unsupportedCritical: [UInt8]?

        var extensions = extensionsSequence.reader()
        guard !extensions.atEnd else { throw DERError("empty extensions") }
        while !extensions.atEnd {
            var ext = try extensions.read(tag: DERTag.sequence).reader()
            let oid = Array(try ext.read(tag: DERTag.oid).value)
            var critical = false
            if let flag = try ext.readOptional(tag: DERTag.boolean) {
                critical = try flag.boolValue()
            }
            let value = try ext.read(tag: DERTag.octetString)
            try ext.expectEnd()

            guard !seen.contains(oid) else { throw DERError("duplicate extension") }
            seen.append(oid)

            var content = value.reader()
            switch oid {
            case OID.subjectKeyIdentifier:
                ski = Array(try content.read(tag: DERTag.octetString).value)
            case OID.authorityKeyIdentifier:
                var aki_ = try content.read(tag: DERTag.sequence).reader()
                // keyIdentifier [0] IMPLICIT OCTET STRING. Issuer and serial are ignored.
                if let keyID = try aki_.readOptional(tag: DERTag.contextPrimitive(0)) {
                    aki = Array(keyID.value)
                }
                _ = try aki_.readOptional(tag: DERTag.contextConstructed(1))
                _ = try aki_.readOptional(tag: DERTag.contextPrimitive(2))
                try aki_.expectEnd()
            case OID.basicConstraints:
                bc = try X509Certificate.parseBasicConstraints(try content.read(tag: DERTag.sequence))
            case OID.keyUsage:
                // webpki ignores keyUsage. The verifier only checks that it is a BIT STRING.
                _ = try content.read(tag: DERTag.bitString)
            case OID.extendedKeyUsage:
                var list = try content.read(tag: DERTag.sequence).reader()
                var oids: [[UInt8]] = []
                while !list.atEnd { oids.append(Array(try list.read(tag: DERTag.oid).value)) }
                eku = oids
            case OID.subjectAltName:
                var list = try content.read(tag: DERTag.sequence).reader()
                var names: [GeneralName] = []
                while !list.atEnd { names.append(try GeneralName.parse(try list.read())) }
                san = names
            case OID.nameConstraints:
                nc = try X509Certificate.parseNameConstraints(try content.read(tag: DERTag.sequence))
            case OID.crlDistributionPoints:
                // Known to webpki. No CRL is used, so the content is not read.
                _ = try content.read(tag: DERTag.sequence)
            default:
                if critical && unsupportedCritical == nil { unsupportedCritical = oid }
                continue
            }
            try content.expectEnd()
        }

        guard let ski, X509Certificate.keyIdentifierLengths.contains(ski.count) else {
            throw DERError("missing or bad subject key identifier")
        }
        guard let aki, X509Certificate.keyIdentifierLengths.contains(aki.count) else {
            throw DERError("missing or bad authority key identifier")
        }
        subjectKeyIdentifier = ski
        authorityKeyIdentifier = aki
        basicConstraints = bc
        extendedKeyUsage = eku
        subjectAltNames = san
        nameConstraints = nc
        unsupportedCriticalExtension = unsupportedCritical
    }

    private static func parseBasicConstraints(_ element: DERElement) throws -> BasicConstraints {
        var r = element.reader()
        var isCA = false
        if let flag = try r.readOptional(tag: DERTag.boolean) { isCA = try flag.boolValue() }
        var pathLen: Int?
        if let n = try r.readOptional(tag: DERTag.integer) { pathLen = try n.smallUnsignedInteger(max: 255) }
        try r.expectEnd()
        return BasicConstraints(isCA: isCA, pathLenConstraint: pathLen)
    }

    private static func parseNameConstraints(_ element: DERElement) throws -> NameConstraints {
        var r = element.reader()
        func subtrees(_ tag: UInt8) throws -> [GeneralName]? {
            guard let list = try r.readOptional(tag: tag) else { return nil }
            var items = list.reader()
            var names: [GeneralName] = []
            while !items.atEnd {
                // GeneralSubtree. webpki rejects minimum and maximum, so the verifier does too.
                var subtree = try items.read(tag: DERTag.sequence).reader()
                names.append(try GeneralName.parse(try subtree.read()))
                try subtree.expectEnd()
            }
            return names
        }
        let permitted = try subtrees(DERTag.contextConstructed(0))
        let excluded = try subtrees(DERTag.contextConstructed(1))
        try r.expectEnd()
        return NameConstraints(permitted: permitted, excluded: excluded)
    }

    /// Parses UTCTime (YYMMDDHHMMSSZ) or GeneralizedTime (YYYYMMDDHHMMSSZ) to Unix seconds.
    static func parseTime(_ element: DERElement) throws -> Int64 {
        let chars = Array(element.value)
        let yearDigits: Int
        switch element.tag {
        case DERTag.utcTime: yearDigits = 2
        case DERTag.generalizedTime: yearDigits = 4
        default: throw DERError("expected a time")
        }
        guard chars.count == yearDigits + 11, chars.last == UInt8(ascii: "Z") else {
            throw DERError("bad time format")
        }
        var index = 0
        func number(_ count: Int) throws -> Int {
            var n = 0
            for _ in 0..<count {
                let c = chars[index]
                guard c >= 0x30 && c <= 0x39 else { throw DERError("bad time digit") }
                n = n * 10 + Int(c - 0x30)
                index += 1
            }
            return n
        }
        var year = try number(yearDigits)
        if yearDigits == 2 { year += year >= 50 ? 1900 : 2000 }
        let month = try number(2), day = try number(2)
        let hour = try number(2), minute = try number(2), second = try number(2)
        guard (1...12).contains(month), hour < 24, minute < 60, second < 60 else {
            throw DERError("time field out of range")
        }
        let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let monthDays = [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day >= 1 && day <= monthDays[month - 1] else { throw DERError("day out of range") }
        return Int64(daysFromCivil(year: year, month: month, day: day)) * 86_400
            + Int64(hour * 3600 + minute * 60 + second)
    }

    /// Days since 1970-01-01 in the proleptic Gregorian calendar (H. Hinnant's algorithm).
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
