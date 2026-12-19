/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// A version for version conditions: one or more numeric core components, SemVer prerelease identifiers,
/// and optional build metadata, which is validated and then ignored.
///
/// This matches the server's evaluator: missing core components compare as zero, so `1.2` equals `1.2.0.0`.
/// Each core component must fit in a 64-bit unsigned integer. Numeric prerelease identifiers can have any length.
internal struct RulesVersion: Equatable {
    private enum Identifier: Equatable {
        case numeric(String)
        case alphanumeric(String)
    }

    private let core: [UInt64]
    private let prerelease: [Identifier]?

    /// Parses a version string, for example `1.2.3-beta.1+build.5`. Returns `nil` for an invalid version.
    init?(_ text: String) {
        var withoutBuild = Substring(text)
        if let plus = text.firstIndex(of: "+") {
            let build = text[text.index(after: plus)...]
            guard !build.isEmpty, !build.contains("+"), build.split(separator: ".", omittingEmptySubsequences: false).allSatisfy(Self.isValidIdentifier) else {
                return nil
            }
            withoutBuild = text[..<plus]
        }

        var coreText = withoutBuild
        var prereleaseText: Substring?
        if let dash = withoutBuild.firstIndex(of: "-") {
            let prerelease = withoutBuild[withoutBuild.index(after: dash)...]
            guard !prerelease.isEmpty else {
                return nil
            }
            coreText = withoutBuild[..<dash]
            prereleaseText = prerelease
        }
        self.init(
            core: coreText.split(separator: ".", omittingEmptySubsequences: false),
            prerelease: prereleaseText?.split(separator: ".", omittingEmptySubsequences: false)
        )
    }

    /// Validates a version that the configuration carries already split. Each core component and each prerelease
    /// identifier must be valid on its own, as Android and the browser SDK check them, so a part that holds a
    /// separator, such as the component `"1.2"`, is invalid. An empty `prerelease` means no prerelease.
    init?(components: [String], prerelease: [String]) {
        self.init(core: components.map { Substring($0) }, prerelease: prerelease.isEmpty ? nil : prerelease.map { Substring($0) })
    }

    private init?(core components: [Substring], prerelease identifiers: [Substring]?) {
        var core: [UInt64] = []
        for component in components {
            guard !component.isEmpty,
                  component.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
                  component == "0" || component.first != "0",
                  let value = UInt64(component) else {
                return nil
            }
            core.append(value)
        }
        guard !core.isEmpty else {
            return nil
        }
        self.core = core

        if let identifiers {
            var prerelease: [Identifier] = []
            for identifier in identifiers {
                guard Self.isValidIdentifier(identifier) else {
                    return nil
                }
                if identifier.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) {
                    guard identifier.count == 1 || identifier.first != "0" else {
                        return nil
                    }
                    prerelease.append(.numeric(String(identifier)))
                } else {
                    prerelease.append(.alphanumeric(String(identifier)))
                }
            }
            self.prerelease = prerelease
        } else {
            self.prerelease = nil
        }
    }

    /// Compares SemVer precedence, extended to any number of core components. Build metadata is ignored.
    func comparePrecedence(to other: RulesVersion) -> ComparisonResult {
        for index in 0..<max(core.count, other.core.count) {
            let left = index < core.count ? core[index] : 0
            let right = index < other.core.count ? other.core[index] : 0
            if left != right {
                return left < right ? .orderedAscending : .orderedDescending
            }
        }
        switch (prerelease, other.prerelease) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        case let (left?, right?):
            for (leftIdentifier, rightIdentifier) in zip(left, right) {
                let ordering = Self.compare(leftIdentifier, rightIdentifier)
                if ordering != .orderedSame {
                    return ordering
                }
            }
            if left.count == right.count {
                return .orderedSame
            }
            return left.count < right.count ? .orderedAscending : .orderedDescending
        }
    }

    private static func compare(_ left: Identifier, _ right: Identifier) -> ComparisonResult {
        switch (left, right) {
        case let (.numeric(left), .numeric(right)):
            // Numeric identifiers have no leading zeros, so a longer one is larger.
            if left.utf8.count != right.utf8.count {
                return left.utf8.count < right.utf8.count ? .orderedAscending : .orderedDescending
            }
            return compareBytes(left, right)
        case (.numeric, .alphanumeric):
            return .orderedAscending
        case (.alphanumeric, .numeric):
            return .orderedDescending
        case let (.alphanumeric(left), .alphanumeric(right)):
            return compareBytes(left, right)
        }
    }

    /// Compares ASCII strings byte by byte, as Rust compares `str`.
    private static func compareBytes(_ left: String, _ right: String) -> ComparisonResult {
        if left.utf8.elementsEqual(right.utf8) {
            return .orderedSame
        }
        return left.utf8.lexicographicallyPrecedes(right.utf8) ? .orderedAscending : .orderedDescending
    }

    private static func isValidIdentifier(_ identifier: Substring) -> Bool {
        !identifier.isEmpty && identifier.utf8.allSatisfy { byte in
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
                || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
                || byte == UInt8(ascii: "-")
        }
    }
}
