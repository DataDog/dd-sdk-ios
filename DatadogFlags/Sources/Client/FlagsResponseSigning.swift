/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit
import Security
import DatadogInternal

extension Flags {
    /// Experimental. Response signing is in preview and works only on the Datadog staging endpoint. The API can change or be removed in a minor release, based on customer feedback.
    ///
    /// Controls optional verification of assignment responses.
    public enum ResponseSigningMode {
        /// Preserve ordinary request and cache behavior without signing work.
        case off
        /// Accept otherwise-valid assignments when verification fails. Intended for initial rollout.
        case observe
        /// Require verification. Verified flags stay in memory only; see expireVerifiedFlags for proof expiry.
        case required
    }

    /// Experimental. Response signing is in preview and works only on the Datadog staging endpoint. The API can change or be removed in a minor release, based on customer feedback.
    ///
    /// Optional response signing. Staging only; production is not supported yet.
    ///
    /// The SDK pins the built-in staging roots. Production support comes in a later release.
    /// For any other endpoint, `observe` has no effect: the SDK logs a warning and sends the ordinary request.
    /// For any other endpoint, `required` fails closed: the SDK logs an error, sends no assignment request,
    /// and returns `FlagsError.responseSigningFailed(reason: .unsupportedSite)` on every fetch.
    public struct ResponseSigningConfiguration {
        public var mode: ResponseSigningMode
        /// Experimental. Controls what `required` mode does when the proof of the last verified response expires.
        ///
        /// - `false` (default): the client keeps serving the last verified flags, and its state changes to `stale`.
        ///   A network attacker can block refreshes and keep the flags at their last verified values. The attacker
        ///   cannot forge values. The guarantee is "verified once", not "fresh". To limit this time, set
        ///   `Flags.Configuration.maxStaleAge`: it applies from the time that the client received the flags.
        /// - `true`: the client state changes to `error`, and evaluations return defaults. This is the strict guarantee.
        ///
        /// A new verified response returns the state to `ready` in both settings. `required` mode persists no flag data,
        /// so after a restart evaluations return defaults until the first verified response. No effect in `observe` or `off`.
        public var expireVerifiedFlags: Bool
        /// Test-only trust anchors in DER form. Production code never sets them, and a response never supplies them.
        internal var trustedRootCertificates: [Data]
        /// Test-only site of `trustedRootCertificates`. The expected leaf SAN host is `ff-cdn.` + this site.
        internal var trustedSite: String
        /// The lowest time, in Unix seconds, that the verifier uses as the device clock. See `FlagsResponseVerifier.buildFloor`.
        internal var buildFloor: UInt64
        /// Experimental and not in the stable API. The verifier of the chain and the signatures. The default is `.native`.
        @_spi(Internal)
        public var verifierImplementation: VerifierImplementation = .native

        public init(
            mode: ResponseSigningMode = .off,
            expireVerifiedFlags: Bool = false
        ) {
            self.init(
                mode: mode,
                trustedRootCertificates: [],
                expireVerifiedFlags: expireVerifiedFlags,
                buildFloor: FlagsResponseVerifier.buildFloor
            )
        }

        /// Tests verify fixtures at their own clock, which is before the build floor. So this initializer
        /// turns the floor off unless a test sets it.
        internal init(
            mode: ResponseSigningMode,
            trustedRootCertificates: [Data],
            trustedSite: String = "datad0g.com",
            expireVerifiedFlags: Bool = false,
            buildFloor: UInt64 = 0
        ) {
            self.mode = mode
            self.expireVerifiedFlags = expireVerifiedFlags
            self.trustedRootCertificates = trustedRootCertificates
            self.trustedSite = trustedSite
            self.buildFloor = buildFloor
        }

        /// Experimental and not in the stable API. The verifier of the certificate chain and the signatures.
        @_spi(Internal)
        public enum VerifierImplementation {
            /// The Swift verifier (CryptoKit). The default.
            case native
            /// The libdd-rc no_std verify core (Rust). The app must link `DDRCVerify.xcframework`. If the core is not
            /// linked, every verification fails closed with `unavailable-crypto`.
            case rust
        }

        /// The staging assignment edge, the only endpoint in `FlagsSigningChainVerifier.environments`.
        internal static func isStagingEndpoint(_ endpoint: URL?) -> Bool {
            FlagsSigningChainVerifier.trust(for: endpoint) != nil
        }

        /// Returns the configuration that the feature applies to `customFlagsEndpoint`.
        /// Outside staging, `observe` is a no-op: the result is `off`, so requests and responses stay unchanged.
        /// Outside staging, `required` stays `required`. No root applies, so every fetch fails closed before a request.
        internal func effective(customFlagsEndpoint: URL?) -> ResponseSigningConfiguration {
            guard mode != .off, !Self.isStagingEndpoint(customFlagsEndpoint) else {
                return self
            }
            if mode == .required {
                DD.logger.error(
                    """
                    Flags response signing is supported only on the Datadog staging endpoint \
                    `https://preview.ff-cdn.datad0g.com` in this SDK version. Production support comes in a later release. \
                    The `required` mode fails closed: the SDK sends no assignment request and evaluations return defaults. \
                    Remove `required`, or use `observe`.
                    """
                )
                return self
            }
            DD.logger.warn(
                """
                Flags response signing is supported only on the Datadog staging endpoint \
                `https://preview.ff-cdn.datad0g.com` in this SDK version. Production support comes in a later release. \
                Response signing is disabled for this configuration, and flags are not verified.
                """
            )
            return ResponseSigningConfiguration()
        }

        /// The time after proof expiry that `required` mode serves the last verified flags: no limit, unless
        /// `expireVerifiedFlags` is set. 0 in `observe` and `off`. `Flags.Configuration.maxStaleAge` is a separate
        /// limit from receipt, which the repository applies in every mode.
        internal var effectiveStaleAge: TimeInterval {
            guard mode == .required, !expireVerifiedFlags else {
                return 0
            }
            return .infinity
        }

        /// The pinned roots and the site of `endpoint`: the test roots when a test sets them, else the built-in trust
        /// of the environment of `endpoint`. `nil` for an endpoint with no environment.
        internal func trust(for endpoint: URL?) -> FlagsSigningChainVerifier.Trust? {
            if !trustedRootCertificates.isEmpty {
                return FlagsSigningChainVerifier.Trust(roots: trustedRootCertificates, site: trustedSite)
            }
            return FlagsSigningChainVerifier.trust(for: endpoint)
        }

        internal func roots(for endpoint: URL?) -> [Data] {
            trust(for: endpoint)?.roots ?? []
        }
    }
}

extension FlagsSigningError {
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

/// Created by verification in this fetcher only. Deliberately never serialized to disk.
internal struct FlagsResponseVerification: Equatable {
    let scope: UUID
    let verifiedAt: TimeInterval
    let expiresAt: TimeInterval
    var cacheScope: String? = nil
    /// The telemetry context of the request of this response, for an `expired-proof` that the repository decides.
    var telemetry: FlagAssignmentsFetcher.SigningTelemetryContext? = nil
    /// The base64 anchor id (`anchorID`) of the pinned root that validated the chain, for telemetry.
    var anchor: String? = nil
    /// The verified response carried a minimum leaf not-before value that the SDK ignored.
    var ignoredMinimumNotBefore = false
    /// The response headers that the signed response list names, with their verified values. `nil` is an absent header.
    /// The SDK acts on these values only, never on a second read of the raw response headers.
    var verifiedResponseHeaders: [String: String?] = [:]

    /// The later of the effective time at the verification (`max(now, timeFloor)`) and `issued-at`, and the monotonic
    /// time of the verification.
    /// A wall clock step back during the process cannot extend the proof: its time is at least `monotonicBaseline`
    /// plus the monotonic time since. The baseline keeps the age that the proof had at the verification.
    var monotonicBaseline: TimeInterval? = nil
    var verifiedUptime: TimeInterval = 0
    /// The build floor and the high-water mark at the verification. The time of the proof is never lower.
    var timeFloor: TimeInterval = 0

    func verifiedResponseHeader(_ name: String) -> String? {
        verifiedResponseHeaders[name] ?? nil
    }

    /// The largest backward clock step after verification that keeps the proof fresh, like the `issued-at` allowance.
    static let backwardClockTolerance: TimeInterval = 30

    /// The time for the expiry of this proof: `max(now, timeFloor, monotonicBaseline + monotonic time since)`.
    func effectiveTime(at now: Date, uptime: TimeInterval = FlagsMonotonicClock.now()) -> TimeInterval {
        var seconds = max(now.timeIntervalSince1970, timeFloor)
        if let monotonicBaseline {
            seconds = max(seconds, monotonicBaseline + max(0, uptime - verifiedUptime))
        }
        return seconds
    }

    /// A proof is fresh from `verifiedAt` (less a 30 s backward clock step) until `expiresAt` at its effective time.
    /// A larger backward step is handled as expiry. The 30 s allowance applies to the device clock only. It never
    /// lowers the effective time.
    ///
    /// `staleAge` keeps a proof that is not fresh usable until `expiresAt + staleAge` at its effective time: it was
    /// verified once in this scope, but it is not fresh. The effective time includes the monotonic time since the
    /// verification, so a wall clock step back cannot extend the stale period.
    func isValid(
        at now: Date,
        scope: UUID,
        staleAge: TimeInterval = 0,
        uptime: TimeInterval = FlagsMonotonicClock.now()
    ) -> Bool {
        let time = effectiveTime(at: now, uptime: uptime)
        let fresh = verifiedAt - Self.backwardClockTolerance <= now.timeIntervalSince1970 && expiresAt > time
        let usableStale = staleAge > 0 && expiresAt + staleAge > time
        return self.scope == scope && (fresh || usableStale)
    }
}

/// A clock that the device owner cannot set. On Darwin, `CLOCK_MONOTONIC` also counts the time that the device sleeps.
internal enum FlagsMonotonicClock {
    static func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }
}

/// Persists the signing floors for each trust anchor: the highest accepted minimum leaf not-before value
/// (the leaf floor, DRAFT wire) and the high-water mark of verified `issued-at` values.
/// This is the only data that `required` mode persists. It holds no flag data.
/// A store keeps the highest value for each key: a lower value never replaces a stored one.
internal protocol FlagsSigningFloorStore: AnyObject {
    /// `waitForRead` (`required`) waits for the first persistent read with no time limit. If the Keychain read fails,
    /// the result is only a value that is already in memory. Without `waitForRead` (`observe`), a read of the file
    /// store (no Keychain entitlement) waits up to 0.5 s. If it is not done, the result is the in-memory value,
    /// and a later lookup reads the file again.
    func value(forKey key: String, waitForRead: Bool) -> UInt64?
    func store(_ value: UInt64, forKey key: String)
}

/// Keeps values in memory only. The verifier uses it when no persistent store is given.
internal final class InMemorySigningFloorStore: FlagsSigningFloorStore {
    @ReadWriteLock
    private var values: [String: UInt64] = [:]

    func value(forKey key: String, waitForRead: Bool) -> UInt64? { values[key] }

    func store(_ value: UInt64, forKey key: String) {
        _values.mutate { $0[key] = max($0[key] ?? 0, value) }
    }
}

/// The file store in the Flags feature data store, in `Library/Caches`. The OS can delete that folder, so the SDK uses
/// it only when the app has no Keychain entitlement.
internal final class DataStoreSigningFloorStore: FlagsSigningFloorStore {
    static let keyPrefix = "response-signing-"
    private let dataStore: any DataStore
    private let readTimeout: TimeInterval
    private let lock = NSLock()
    /// Keys that were read from disk or written, with their value. `nil` means "read, no value".
    private var values: [String: UInt64?] = [:]

    init(dataStore: any DataStore, readTimeout: TimeInterval = 0.5) {
        self.dataStore = dataStore
        self.readTimeout = readTimeout
    }

    func value(forKey key: String, waitForRead: Bool) -> UInt64? {
        if let read = read(forKey: key, waitForRead: waitForRead) {
            return read
        }
        lock.lock()
        defer { lock.unlock() }
        return values[key] ?? nil
    }

    /// Returns `.none` when the read did not finish in time (`observe` only), and `.some(nil)` when no value is stored.
    func read(forKey key: String, waitForRead: Bool) -> UInt64?? {
        lock.lock()
        if let cached = values[key] {
            lock.unlock()
            return .some(cached)
        }
        lock.unlock()
        // Verification runs on the assignment fetch queue, never on the data store queue, so waiting is safe.
        // `required` waits for the read: it must never skip a floor. `observe` waits a short time.
        let group = DispatchGroup()
        group.enter()
        var read: UInt64??
        dataStore.value(forKey: Self.keyPrefix + key) { [lock] result in
            let value = result.data().flatMap { String(data: $0, encoding: .utf8) }.flatMap(UInt64.init)
            lock.lock()
            read = .some(value)
            lock.unlock()
            group.leave()
        }
        if waitForRead {
            group.wait()
        } else {
            _ = group.wait(timeout: .now() + readTimeout)
        }
        lock.lock()
        defer { lock.unlock() }
        guard let read else {
            // `observe` only: the read did not finish in time. Try again on the next verification.
            return .none
        }
        let merged = [values[key] ?? nil, read].compactMap { $0 }.max()
        values[key] = .some(merged)
        return .some(merged)
    }

    func store(_ value: UInt64, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        if let stored = values[key] ?? nil, stored >= value {
            return
        }
        values[key] = .some(value)
        dataStore.setValue(Data(String(value).utf8), forKey: Self.keyPrefix + key, version: dataStoreDefaultKeyVersion)
    }
}

/// Reads and writes generic password items of the response signing service.
internal protocol FlagsKeychain {
    func read(account: String) throws -> Data?
    func write(_ data: Data, account: String) throws
}

internal struct SystemFlagsKeychain: FlagsKeychain {
    static let service = "com.datadoghq.flags.response-signing"

    struct Failure: Error {
        let status: OSStatus
    }

    private func query(_ account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    func read(account: String) throws -> Data? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw Failure(status: status)
        }
        return result as? Data
    }

    func write(_ data: Data, account: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(attributes) { $1 } as CFDictionary, nil)
            if status == errSecDuplicateItem {
                // Another writer added the item after the update. Update it now.
                status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
            }
        }
        guard status == errSecSuccess else {
            throw Failure(status: status)
        }
    }

    /// Tests only: removes an item.
    func delete(account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

/// Persists the signing floors in the Keychain (service `com.datadoghq.flags.response-signing`, account = key,
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). The items stay after a reinstall and a `Library/Caches` cleanup.
/// - A failed Keychain read (for example before the first unlock) is retried on the next read. The values in memory
///   stay a lower bound in the meantime.
/// - A write reads the stored value, compares and writes under one lock for all instances, so two SDK instances
///   never lower a value.
/// - Without a Keychain entitlement (`errSecMissingEntitlement`), the store uses the file store from then on.
/// - When another Keychain call fails, the store keeps the value in memory for the process.
internal final class KeychainSigningFloorStore: FlagsSigningFloorStore {
    /// The highest value known for each key, shared by all stores over the same Keychain items. It is a lower bound
    /// of the stored value. Its lock also serializes read-compare-write of the Keychain items.
    final class SharedValues {
        /// All stores over the system Keychain in this process, for example of two SDK cores, share these values.
        static let process = SharedValues()
        fileprivate let lock = NSLock()
        fileprivate var values: [String: UInt64] = [:]
    }

    private let keychain: any FlagsKeychain
    private let fileStore: DataStoreSigningFloorStore?
    private let shared: SharedValues
    private let lock = NSLock()
    /// Keys whose stored value this store read completely. A failed read is retried.
    private var readKeys: Set<String> = []
    /// `true` after a Keychain call returned `errSecMissingEntitlement`.
    private var usesFileStore = false
    private var keychainLock: NSLock { shared.lock }
    private var values: [String: UInt64] {
        get { shared.values }
        set { shared.values = newValue }
    }

    /// Production uses the system Keychain and the shared values of the process. A test Keychain gets its own values,
    /// unless the test gives shared values.
    init(fileStore: DataStoreSigningFloorStore?, keychain: (any FlagsKeychain)? = nil, shared: SharedValues? = nil) {
        self.keychain = keychain ?? SystemFlagsKeychain()
        self.fileStore = fileStore
        self.shared = shared ?? (keychain == nil ? .process : SharedValues())
    }

    func value(forKey key: String, waitForRead: Bool) -> UInt64? {
        lock.lock()
        let wasRead = readKeys.contains(key)
        let useFile = usesFileStore
        lock.unlock()
        if useFile {
            return fileValue(forKey: key, waitForRead: waitForRead)
        }
        keychainLock.lock()
        if wasRead {
            defer { keychainLock.unlock() }
            return values[key]
        }
        do {
            let stored = try keychain.read(account: key).flatMap(Self.decode)
            defer { keychainLock.unlock() }
            let merged = [values[key], stored].compactMap { $0 }.max()
            if let merged {
                values[key] = merged
            }
            lock.lock()
            readKeys.insert(key)
            lock.unlock()
            return merged
        } catch let failure as SystemFlagsKeychain.Failure where failure.status == errSecMissingEntitlement {
            keychainLock.unlock()
            useFileStore()
            return fileValue(forKey: key, waitForRead: waitForRead)
        } catch {
            defer { keychainLock.unlock() }
            return values[key]
        }
    }

    func store(_ value: UInt64, forKey key: String) {
        lock.lock()
        let useFile = usesFileStore
        lock.unlock()
        if useFile {
            return storeInFile(value, forKey: key)
        }
        keychainLock.lock()
        var target = max(values[key] ?? 0, value)
        do {
            let stored = try keychain.read(account: key).flatMap(Self.decode)
            // Never write a lower value: another instance or process can have written a higher one.
            if stored.map({ $0 < target }) ?? true {
                try keychain.write(Self.encode(target), account: key)
            }
            target = max(target, stored ?? 0)
        } catch let failure as SystemFlagsKeychain.Failure where failure.status == errSecMissingEntitlement {
            keychainLock.unlock()
            useFileStore()
            return storeInFile(value, forKey: key)
        } catch {
            // A failed Keychain call keeps the value in memory for this process. The response is still accepted.
        }
        values[key] = max(values[key] ?? 0, target)
        keychainLock.unlock()
    }

    private func useFileStore() {
        lock.lock()
        usesFileStore = true
        lock.unlock()
    }

    private func fileValue(forKey key: String, waitForRead: Bool) -> UInt64? {
        let read = fileStore?.value(forKey: key, waitForRead: waitForRead)
        keychainLock.lock()
        defer { keychainLock.unlock() }
        let merged = [values[key], read].compactMap { $0 }.max()
        if let merged {
            values[key] = merged
        }
        return merged
    }

    private func storeInFile(_ value: UInt64, forKey key: String) {
        // The file is the store. Write it only after its value was read, so a lower value never replaces it.
        // `observe` waits for that read at most the short read timeout.
        if case .some = fileStore?.read(forKey: key, waitForRead: false) {
            fileStore?.store(value, forKey: key)
        }
        keychainLock.lock()
        values[key] = max(values[key] ?? 0, value)
        keychainLock.unlock()
    }

    private static func encode(_ value: UInt64) -> Data { Data(String(value).utf8) }
    private static func decode(_ data: Data) -> UInt64? { String(data: data, encoding: .utf8).flatMap(UInt64.init) }
}

internal final class FlagsResponseVerifier {
    /// The build floor (2026-11-25T00:00:00Z), in Unix seconds. The verifier never uses a device clock before it, so a
    /// leaf that expired before this release never verifies again. The release process sets it to the release date
    /// or shortly before it. It must never be later than the release build time.
    static let buildFloor: UInt64 = 1_795_564_800

    static func leafFloorKey(_ anchorKey: String) -> String { "minimum-leaf-not-before-" + anchorKey }
    static func highWaterMarkKey(_ anchorKey: String) -> String { "issued-at-high-water-mark-" + anchorKey }
    let scope = UUID()
    let configuration: Flags.ResponseSigningConfiguration
    let floorStore: any FlagsSigningFloorStore
    let uptime: () -> TimeInterval

    init(
        configuration: Flags.ResponseSigningConfiguration,
        floorStore: any FlagsSigningFloorStore = InMemorySigningFloorStore(),
        uptime: @escaping () -> TimeInterval = FlagsMonotonicClock.now
    ) {
        self.configuration = configuration
        self.floorStore = floorStore
        self.uptime = uptime
    }
    /// Hash only configuration/identity, excluding nonce and subject. Subject matching is a separate repository gate.
    func cacheScope(
        request: URLRequest,
        environment: String,
        customHeaderNames: [String],
        flagSelection: CanonicalFlagSelection? = nil
    ) -> String {
        var data = Data("datadog.flags.response-signing.cache.v1\0".utf8)
        func append(_ value: Data) {
            Self.appendInteger(UInt64(value.count), to: &data)
            data.append(value)
        }
        append(Data(String(describing: configuration.mode).utf8))
        // The RFC 9421 profile. A scope of the earlier transcript protocol never matches.
        append(Data("rfc9421".utf8))
        append(Data((request.url?.absoluteString ?? "").utf8))
        append(Data(environment.utf8))
        data.append(flagSelection == nil ? 0 : 1)
        if let flagSelection {
            for values in [flagSelection.tags, flagSelection.keyPatterns] {
                Self.appendInteger(UInt64(values.count), to: &data)
                for value in values { append(Data(value.utf8)) }
            }
        }
        // The RUM application ID is not in the scope: RUM can start, stop or change during a session.
        // Each response signature still covers `dd-application-id` when the request has it.
        let candidateNames = customHeaderNames.map { $0.lowercased() } + [
            "dd-client-token", "authorization", "content-type", "x-rkyv", "x-use-cache",
            "x-dd-feature-flags-capabilities"
        ]
        let names = Set(candidateNames)
            .subtracting(["dd-application-id", "accept-signature", "content-digest"])
            .sorted()
        for name in names {
            append(Data(name.utf8))
            if let value = request.value(forHTTPHeaderField: name) {
                data.append(1)
                append(Data(value.trimmingCharacters(in: CharacterSet(charactersIn: " \t")).utf8))
            } else {
                data.append(0)
            }
        }
        for root in configuration.roots(for: request.url) {
            append(root)
        }
        return Self.hex(Self.digest(data))
    }

    static func cacheKey(clientName: String) -> String {
        // Keep one observe entry per client. The encoded entry carries its trust scope.
        "response-signing-v1-observe-" + hex(digest(Data(clientName.utf8)))
    }

    func prepare(_ original: URLRequest) throws -> URLRequest {
        let roots = configuration.roots(for: original.url)
        if configuration.mode == .required && roots.isEmpty {
            // Only the staging endpoint has a built-in root.
            throw FlagsSigningError.unsupportedSite
        }
        guard roots.count <= 4,
            roots.allSatisfy({ !$0.isEmpty && $0.count <= 4_096 })
        else {
            throw FlagsSigningError.invalidCertificate
        }
        return try prepareSigned(original)
    }

    /// 16 bytes from the system CSPRNG, as 32 lowercase hex digits. A new value for each request.
    static func randomNonce() throws -> String {
        var nonce = [UInt8](repeating: 0, count: 16)
        let status = nonce.withUnsafeMutableBytes { bytes in
            guard let address = bytes.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, bytes.count, address)
        }
        guard status == errSecSuccess else {
            throw FlagsSigningError.unavailableCrypto
        }
        return hex(Data(nonce))
    }

    /// The device clock and the time that the verifier uses for every time check.
    struct ProofClock {
        let deviceNow: TimeInterval
        /// The build floor and the high-water marks of the configured roots.
        let timeFloor: TimeInterval
        /// `effectiveNow = max(now, timeFloor)`.
        let seconds: TimeInterval
    }

    /// effectiveNow = max(now, build floor, high-water mark). A clock set back cannot make an older proof or leaf
    /// valid again. The marks of all configured roots apply: each one is a time that a trusted signer reached.
    func proofClock(roots: [Data], now: Date) -> ProofClock {
        let deviceNow = now.timeIntervalSince1970
        var timeFloor = Double(configuration.buildFloor)
        for data in roots {
            let key = Self.highWaterMarkKey(Self.hex(Self.digest(data)))
            if let mark = floorStore.value(forKey: key, waitForRead: configuration.mode == .required) {
                timeFloor = max(timeFloor, Double(mark))
            }
        }
        return ProofClock(deviceNow: deviceNow, timeFloor: timeFloor, seconds: max(deviceNow, timeFloor))
    }

    /// Runs after the signature check: applies the leaf floor, moves the client state and builds the proof.
    func admit(
        chain: FlagsSigningChainVerifier.VerifiedChain,
        created: UInt64,
        expires: UInt64,
        clock: ProofClock,
        responseHeaders: [(name: String, value: String)],
        minimumNotBefore: UInt64?
    ) throws -> FlagsResponseVerification {
        // The floor applies to the leaf only. It is never compared with an intermediate.
        let anchorKey = Self.hex(Self.digest(chain.anchor))
        let required = configuration.mode == .required
        if let stored = floorStore.value(forKey: Self.leafFloorKey(anchorKey), waitForRead: required),
            chain.leafNotBefore < Double(stored) {
            throw FlagsSigningError.revokedCertificate
        }
        // Every check passed. One response moves the mark at most 30 s past the device clock, so a leaked key
        // cannot move it far into the future.
        let deviceNow = clock.deviceNow
        if deviceNow + 30 >= 0 {
            floorStore.store(min(created, UInt64(deviceNow + 30)), forKey: Self.highWaterMarkKey(anchorKey))
        }
        var verification = FlagsResponseVerification(scope: scope, verifiedAt: deviceNow, expiresAt: Double(expires))
        // A proof that arrives late in its window keeps its deadline: `verify` accepts `created` up to 30 s after
        // the effective time, and the proof is never fresh longer than `expires - created`.
        verification.monotonicBaseline = max(clock.seconds, Double(created))
        verification.verifiedUptime = uptime()
        verification.timeFloor = clock.timeFloor
        verification.anchor = chain.anchorID
        for (name, value) in responseHeaders {
            verification.verifiedResponseHeaders[name] = .some(value)
        }
        if let minimumNotBefore {
            // A response must never revoke its own leaf.
            if Double(minimumNotBefore) > chain.leafNotBefore {
                verification.ignoredMinimumNotBefore = true
            } else {
                floorStore.store(minimumNotBefore, forKey: Self.leafFloorKey(anchorKey))
            }
        }
        return verification
    }

    static func digest(_ data: Data) -> Data { FlagsResponseSignature.digest(data) }
    static func hex(_ data: Data) -> String { FlagsResponseSignature.hex(data) }
    static func appendInteger<T: FixedWidthInteger>(_ value: T, to output: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { output.append(contentsOf: $0) }
    }
}

// MARK: - The chain and signature verifiers

extension FlagsResponseVerifier {
    /// Step 9, the chain rules of `FlagsSigningChainVerifier`. Then steps 10 and 11: the body digest and the leaf
    /// signature over the signature base. `configuration.verifierImplementation` selects the verifier of step 11.
    func checkChainAndSignature(
        proof: FlagsResponseSignature.Proof,
        body: Data,
        trust: FlagsSigningChainVerifier.Trust,
        at seconds: TimeInterval
    ) throws -> FlagsSigningChainVerifier.VerifiedChain {
        let result = FlagsSigningChainVerifier.verifyChain(
            leaf: proof.leafDER,
            intermediates: proof.intermediateDERs,
            trust: trust,
            created: proof.created,
            expires: proof.expires,
            now: seconds
        )
        let chain = try result.get()
        switch configuration.verifierImplementation {
        case .native:
            try FlagsResponseSignature.verifySignature(proof, body: body, leafPublicKey: chain.leafPublicKey)
        case .rust:
            let signatureIsValid = try checkWithRustCore(proof: proof, chain: chain, trust: trust, at: seconds)
            try FlagsResponseSignature.checkBody(proof, body: body)
            try FlagsResponseSignature.checkSignatureEncoding(proof.signature)
            guard signatureIsValid else {
                throw FlagsResponseSignature.Failure(.invalidSignature, "signature-mismatch")
            }
        }
        return chain
    }

    /// Experimental. The libdd-rc verify core checks the chain again under the root that anchors it, and checks the
    /// leaf signature. Option A of the core verifies the RC `DetachedSignature` protocol, not the FFE profile, so the
    /// FFE chain rules run first in `FlagsSigningChainVerifier`. A reject of the core is a reject. The SDK never falls
    /// back to `.native`. Returns the leaf signature result of the core.
    func checkWithRustCore(
        proof: FlagsResponseSignature.Proof,
        chain: FlagsSigningChainVerifier.VerifiedChain,
        trust: FlagsSigningChainVerifier.Trust,
        at seconds: TimeInterval
    ) throws -> Bool {
        guard let entry = FlagsRustVerifyCore.entry else {
            throw FlagsSigningRejection(.unavailableCrypto, "crypto-provider")
        }
        // The chain verifier accepted the leaf, so its profile check gives the subject key identifier.
        var leaf = try FlagsSigningCertificate(der: proof.leafDER)
        try leaf.checkProfile(.leaf, index: 0)
        let code = FlagsRustVerifyCore.verify(
            entry: entry,
            roots: [chain.anchor],
            certificates: [proof.leafDER] + proof.intermediateDERs,
            host: trust.leafHost,
            now: Int64(seconds.rounded(.down)),
            message: Data(proof.signatureBase.utf8),
            certificateID: leaf.subjectKeyID ?? Data(),
            signature: proof.signature
        )
        // The shared map of the core results, the same in iOS and Android.
        switch code {
        case FlagsRustVerifyCore.accepted, FlagsRustVerifyCore.signature:
            // 17 is `signature-mismatch`, after the digest and the signature encoding checks.
            return code == FlagsRustVerifyCore.accepted
        case FlagsRustVerifyCore.certExpired, FlagsRustVerifyCore.certFutureValidity:
            throw FlagsSigningRejection(.expiredProof)
        case FlagsRustVerifyCore.leafNameMismatch:
            throw FlagsSigningRejection(.invalidCertificate, "leaf-site-host")
        case FlagsRustVerifyCore.chainNameConstraint:
            throw FlagsSigningRejection(.invalidCertificate, "name-constraints-permitted")
        case FlagsRustVerifyCore.invalidArgument, FlagsRustVerifyCore.internalError, FlagsRustVerifyCore.callbackMissing:
            throw FlagsSigningRejection(.unavailableCrypto, "crypto-provider")
        default:
            throw FlagsSigningRejection(.invalidCertificate, "chain")
        }
    }
}

/// Experimental. The C entry point `ddrc_webpki_verify` of the libdd-rc no_std verify core (`ddrc-webpki`, option A,
/// `lib/rc-x509-thin/webpki-ffi/capi`). See `DatadogFlags/RustVerifier/README.md`. DatadogFlags finds the symbol at
/// run time, so the `DatadogFlags` product links no Rust. The optional `DatadogFlagsRustVerifier` target links the
/// core. The host crypto callback uses CryptoKit, ECDSA P-256 with SHA-256.
internal enum FlagsRustVerifyCore {
    typealias Callback = @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int
    ) -> Bool
    typealias Entry = @convention(c) (
        UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, Int64,
        UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, Callback?, UnsafeMutableRawPointer?
    ) -> Int32

    /// The `DDRC_WEBPKI_*` results that the SDK maps (`ddrc_webpki.h`). Other values are `invalid-certificate`, rule
    /// `chain`.
    static let accepted: Int32 = 0
    static let certExpired: Int32 = 8
    static let certFutureValidity: Int32 = 9
    static let leafNameMismatch: Int32 = 10
    static let chainNameConstraint: Int32 = 11
    static let signature: Int32 = 17
    /// An argument error, also a clock outside 0 to 253402300799 s.
    static let invalidArgument: Int32 = 18
    /// The core panicked. The panic does not cross the C boundary.
    static let internalError: Int32 = 21
    static let callbackMissing: Int32 = 22

    static let symbol = "ddrc_webpki_verify"

    /// `ddrc_webpki_verify`, or `nil` when the app does not link the core. `RTLD_DEFAULT` is `(void *)-2` on Darwin.
    static let entry: Entry? = {
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbol) else {
            return nil
        }
        return unsafeBitCast(address, to: Entry.self)
    }()

    /// Every signature is ASN.1 DER: the certificate signatures and the leaf signature over the message. The callback
    /// applies the strict DER rules of the Swift verifier.
    static let callback: Callback = { _, _, key, keyCount, message, messageCount, signature, signatureCount in
        guard let key, let signature else {
            return false
        }
        let keyData = Data(bytes: key, count: keyCount)
        let messageData = message.map { Data(bytes: $0, count: messageCount) } ?? Data()
        let signatureData = Data(bytes: signature, count: signatureCount)
        guard FlagsSigningCertificate.isStrictSignature(signatureData),
            let publicKey = try? P256.Signing.PublicKey(x963Representation: keyData),
            let parsed = try? P256.Signing.ECDSASignature(derRepresentation: signatureData)
        else {
            return false
        }
        return publicKey.isValidSignature(parsed, for: messageData)
    }

    /// A list of (u32 little-endian length, DER), the `CertList` format of the core.
    static func certificateList(_ certificates: [Data]) -> Data {
        var list = Data()
        for certificate in certificates {
            var count = UInt32(certificate.count).littleEndian
            withUnsafeBytes(of: &count) { list.append(contentsOf: $0) }
            list.append(certificate)
        }
        return list
    }

    /// `rc.x509.signature.v1.DetachedSignature { bytes cert_id = 1; bytes signature = 2; }`. The core takes an ASN.1
    /// DER signature, so the raw `r || s` signature (RFC 9421) is converted. A signature that does not convert gets an
    /// empty DER SEQUENCE in its place: the core reports 17, and Swift rejects it later with its own rule code.
    static func envelope(certificateID: Data, signature raw: Data) -> Data {
        let parsed = raw.count == 64 ? try? P256.Signing.ECDSASignature(rawRepresentation: raw) : nil
        let signature = parsed?.derRepresentation ?? Data([0x30, 0x00])
        var envelope = Data()
        for (tag, value) in [(UInt8(0x0A), certificateID), (UInt8(0x12), signature)] where value.count < 128 {
            envelope.append(tag)
            envelope.append(UInt8(value.count))
            envelope.append(value)
        }
        return envelope
    }

    // swiftlint:disable:next function_parameter_count
    static func verify(
        entry: Entry,
        roots: [Data],
        certificates: [Data],
        host: String,
        now: Int64,
        message: Data,
        certificateID: Data,
        signature: Data
    ) -> Int32 {
        let rootList = [UInt8](certificateList(roots))
        let certificateBytes = [UInt8](certificateList(certificates))
        let hostBytes = [UInt8](host.utf8)
        let messageBytes = [UInt8](message)
        let envelopeBytes = [UInt8](envelope(certificateID: certificateID, signature: signature))
        return entry(
            rootList,
            rootList.count,
            certificateBytes,
            certificateBytes.count,
            hostBytes,
            hostBytes.count,
            now,
            messageBytes,
            messageBytes.count,
            envelopeBytes,
            envelopeBytes.count,
            callback,
            nil
        )
    }
}
