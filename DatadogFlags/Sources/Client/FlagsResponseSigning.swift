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

        /// An environment that serves signed assignments: its assignment endpoint host, its configured site and
        /// its built-in roots. The expected leaf SAN host is `ff-cdn.` + the site, not the endpoint host.
        internal struct SigningEnvironment {
            let endpointHost: String
            let site: String
            let roots: [Data]
        }

        /// One entry for each environment. Only staging (`datad0g.com`) serves signed assignments in this release.
        /// `DatadogSite` has no staging case, so staging is selected with `customFlagsEndpoint`. A custom or proxy
        /// endpoint has no entry: `required` fails closed with `unsupported-site`. An environment can have more
        /// than one root, so a new root can be added before the old root is removed.
        internal static let environments: [SigningEnvironment] = [
            SigningEnvironment(endpointHost: "preview.ff-cdn.datad0g.com", site: "datad0g.com", roots: [stagingRoot])
        ]

        /// The environment of an `https` endpoint on the default port, with no user or password.
        internal static func environment(for endpoint: URL?) -> SigningEnvironment? {
            guard let endpoint = endpoint,
                let parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
                parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(),
                parts.port == nil || parts.port == 443, parts.user == nil, parts.password == nil
            else {
                return nil
            }
            return environments.first { $0.endpointHost == host }
        }

        /// The staging assignment edge, the only endpoint in `environments`.
        internal static func isStagingEndpoint(_ endpoint: URL?) -> Bool {
            environment(for: endpoint) != nil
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

        internal func roots(for endpoint: URL?) -> [Data] {
            if !trustedRootCertificates.isEmpty {
                return trustedRootCertificates
            }
            return Self.environment(for: endpoint)?.roots ?? []
        }

        /// The host that one leaf SAN entry must equal: `ff-cdn.` + the configured site. `nil` with no environment.
        internal func signingHost(for endpoint: URL?) -> String? {
            if !trustedRootCertificates.isEmpty {
                return "ff-cdn." + trustedSite
            }
            return Self.environment(for: endpoint).map { "ff-cdn." + $0.site }
        }

        /// `CN=Datadog Customer Signing Root CA - staging`, the built-in staging anchor.
        /// SHA-256 of the DER: `0e469f3cecc9cd51fd64373879636540512d56e99eecd70361c78b98c47ea934`.
        /// Subject key identifier: `aa5e91e52cdb130d175eed1010a501c0ef45d60d`. Valid until 2036-11-16.
        /// Leaf and intermediate certificates rotate on the server and are never pinned.
        internal static let stagingRoot: Data = {
            let base64 =
                "MIIB0TCCAXigAwIBAgIUeuKLTmp+6/G7at2Gdr8kEvQXr+MwCgYIKoZIzj0EAwIwNTEzMDEGA1UEAxMqRGF0YWRvZyBDdXN0b21l" +
                "ciBTaWduaW5nIFJvb3QgQ0EgLSBzdGFnaW5nMB4XDTI2MTExOTIzNTYzOVoXDTM2MTExNjIzNTcwOVowNTEzMDEGA1UEAxMqRGF0" +
                "YWRvZyBDdXN0b21lciBTaWduaW5nIFJvb3QgQ0EgLSBzdGFnaW5nMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEnqgqgmas0ot4" +
                "6nCUq418zkd+SCG5EzGmtxKAFSAT4rGTtmylNee/9Asw5nKeV5eLN5Ki7zZ/3wBgIBL/owvov6NmMGQwDgYDVR0PAQH/BAQDAgEG" +
                "MBIGA1UdEwEB/wQIMAYBAf8CAQIwHQYDVR0OBBYEFKpekeUs2xMNF17tEBClAcDvRdYNMB8GA1UdIwQYMBaAFKpekeUs2xMNF17t" +
                "EBClAcDvRdYNMAoGCCqGSM49BAMCA0cAMEQCIC6R3Cx6TgUbrKOr+jG2wvrbmNLt97tVUqEOne3nKrdtAiAXfSsjQefOVfiEFg+5" +
                "G3ksGZzZTkfOPxf0Zl1WOqmrgA=="
            // swiftlint:disable:next force_unwrapping
            return Data(base64Encoded: base64)!
        }()
    }
}

/// Created by verification in this fetcher only. Deliberately never serialized to disk.
internal struct FlagsResponseVerification: Equatable {
    let scope: UUID
    let verifiedAt: TimeInterval
    let expiresAt: TimeInterval
    var cacheScope: String? = nil
    /// The telemetry context of the request of this response, for an `expired-proof` that the repository decides.
    var telemetry: FlagAssignmentsFetcher.SigningTelemetryContext? = nil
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
    static let maximumIntermediates = 3
    static let prefix = "x-datadog-feature-flags-"
    static let maximumResponseBytes = 2 * 1_024 * 1_024
    static let flagSelectionIgnoredHeader = "dd-flag-selection-ignored"
    /// The build floor (2026-11-25T00:00:00Z), in Unix seconds. The verifier never uses a device clock before it, so a
    /// leaf that expired before this release never verifies again. The release process sets it to the release date
    /// or shortly before it. It must never be later than the release build time.
    static let buildFloor: UInt64 = 1_795_564_800

    /// The longest leaf validity, `notAfter - notBefore`: 72 hours and 5 minutes, as the edge and the issuance policy.
    static let maximumLeafLifetime: TimeInterval = 259_500

    /// F16: a leaf never spans more than the issuance policy, as the edge checks before it signs.
    static func isAllowedLeafLifetime(notBefore: TimeInterval, notAfter: TimeInterval) -> Bool {
        notAfter - notBefore <= maximumLeafLifetime
    }

    static func leafFloorKey(_ anchorKey: String) -> String { "minimum-leaf-not-before-" + anchorKey }
    static func highWaterMarkKey(_ anchorKey: String) -> String { "issued-at-high-water-mark-" + anchorKey }
    let scope = UUID()
    let configuration: Flags.ResponseSigningConfiguration
    let floorStore: any FlagsSigningFloorStore
    let uptime: () -> TimeInterval
    /// The configured and bundled roots, parsed once instead of on each verification.
    let parsedRoots: [Data: FlagsSigningCertificate]
    /// The rule failure of a root that the anchor rules reject, for example a root with nameConstraints.
    let rootFailures: [Data: FlagsSigningRuleFailure]

    init(
        configuration: Flags.ResponseSigningConfiguration,
        floorStore: any FlagsSigningFloorStore = InMemorySigningFloorStore(),
        uptime: @escaping () -> TimeInterval = FlagsMonotonicClock.now
    ) {
        self.configuration = configuration
        self.floorStore = floorStore
        self.uptime = uptime
        var parsedRoots: [Data: FlagsSigningCertificate] = [:]
        var rootFailures: [Data: FlagsSigningRuleFailure] = [:]
        let builtIn = Flags.ResponseSigningConfiguration.environments.flatMap(\.roots)
        for data in configuration.trustedRootCertificates + builtIn {
            do {
                parsedRoots[data] = try FlagsSigningCertificate(der: data, role: .anchor)
            } catch let failure as FlagsSigningRuleFailure {
                rootFailures[data] = failure
            } catch {
                continue
            }
        }
        self.parsedRoots = parsedRoots
        self.rootFailures = rootFailures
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

    static func checkProofTime(issuedAt: UInt64, expiresAt: UInt64, at seconds: TimeInterval) throws {
        guard Double(issuedAt) <= seconds + 30, Double(expiresAt) > seconds,
            expiresAt > issuedAt, expiresAt - issuedAt <= 300
        else {
            throw FlagsSigningError.expiredProof
        }
    }

    /// A leaf and its intermediates that chain to `anchor`, a configured root.
    struct VerifiedChain {
        let leaf: FlagsSigningCertificate
        let anchor: Data
    }

    /// The chain rules, in the corpus order: the certificate profiles, the chain links, the nameConstraints of
    /// each intermediate, the site host, the leaf lifetime, then the time rules. A root that issued the chain but
    /// is outside its validity window is `expired-proof`, as in the browser and Android.
    func checkChain(
        leafDER: Data,
        intermediateDERs: [Data],
        roots: [Data],
        expectedHost: String,
        issuedAt: UInt64,
        expiresAt: UInt64,
        at seconds: TimeInterval
    ) throws -> VerifiedChain {
        let leaf = try FlagsSigningCertificate(der: leafDER, role: .leaf)
        let intermediates = try intermediateDERs.map { try FlagsSigningCertificate(der: $0, role: .intermediate) }
        // Path: leaf -> intermediate[0] -> ... -> intermediate[n-1] -> pinned root.
        var child = leaf
        for (index, intermediate) in intermediates.enumerated() {
            guard let pathLength = intermediate.pathLength, pathLength >= index else {
                throw FlagsSigningError.invalidCertificate
            }
            try Self.verifyChild(child, parent: intermediate)
            child = intermediate
        }
        guard let last = intermediates.last else {
            throw FlagsSigningError.invalidProof
        }
        var anchor: Data?
        var issuerOutsideWindow = false
        for data in roots {
            guard let root = parsedRoots[data],
                root.pathLength.map({ $0 >= intermediates.count }) ?? true,
                (try? Self.verifyChild(last, parent: root)) != nil
            else { continue }
            guard root.notBefore <= seconds, seconds < root.notAfter,
                Double(issuedAt) >= root.notBefore, Double(expiresAt) <= root.notAfter
            else {
                issuerOutsideWindow = true
                continue
            }
            anchor = data
            break
        }
        guard let anchor else {
            if !issuerOutsideWindow, let failure = roots.lazy.compactMap({ self.rootFailures[$0] }).first {
                throw failure
            }
            throw issuerOutsideWindow ? FlagsSigningError.expiredProof : FlagsSigningError.invalidCertificate
        }
        // Each name-constrained intermediate applies. Its permitted subtrees are a union.
        for subtrees in intermediates.compactMap(\.permittedSubtrees) {
            guard leaf.dnsNames.allSatisfy({ name in subtrees.contains { FlagsSigningCertificate.isInside(name, subtree: $0) } }) else {
                throw FlagsSigningRuleFailure(.invalidCertificate, "name-constraints-permitted")
            }
        }
        let host = expectedHost.lowercased()
        guard leaf.dnsNames.contains(host) else {
            throw FlagsSigningRuleFailure(.invalidCertificate, "leaf-site-host")
        }
        guard Self.isAllowedLeafLifetime(notBefore: leaf.notBefore, notAfter: leaf.notAfter) else {
            throw FlagsSigningError.invalidCertificate
        }
        for certificate in [leaf] + intermediates {
            guard certificate.notBefore <= seconds, seconds < certificate.notAfter,
                Double(issuedAt) >= certificate.notBefore, Double(expiresAt) <= certificate.notAfter
            else {
                throw FlagsSigningError.expiredProof
            }
        }
        return VerifiedChain(leaf: leaf, anchor: anchor)
    }

    /// Runs after the signature check: applies the leaf floor, moves the client state and builds the proof.
    func admit(
        chain: VerifiedChain,
        issuedAt: UInt64,
        expiresAt: UInt64,
        clock: ProofClock,
        responseHeaders: [(name: String, value: String?)],
        minimumNotBefore: UInt64?
    ) throws -> FlagsResponseVerification {
        let leaf = chain.leaf
        // The floor applies to the leaf only. It is never compared with an intermediate.
        let anchorKey = Self.hex(Self.digest(chain.anchor))
        let required = configuration.mode == .required
        if let stored = floorStore.value(forKey: Self.leafFloorKey(anchorKey), waitForRead: required),
            leaf.notBefore < Double(stored) {
            throw FlagsSigningError.revokedCertificate
        }
        // Every check passed. One response moves the mark at most 30 s past the device clock, so a leaked key
        // cannot move it far into the future.
        let deviceNow = clock.deviceNow
        if deviceNow + 30 >= 0 {
            floorStore.store(min(issuedAt, UInt64(deviceNow + 30)), forKey: Self.highWaterMarkKey(anchorKey))
        }
        var verification = FlagsResponseVerification(scope: scope, verifiedAt: deviceNow, expiresAt: Double(expiresAt))
        // A proof that arrives late in its window keeps its deadline: `verify` accepts `issued-at` up to 30 s after
        // the effective time, and the proof is never fresh longer than `expires-at - issued-at`.
        verification.monotonicBaseline = max(clock.seconds, Double(issuedAt))
        verification.verifiedUptime = uptime()
        verification.timeFloor = clock.timeFloor
        for (name, value) in responseHeaders {
            verification.verifiedResponseHeaders[name] = .some(value)
        }
        if let minimumNotBefore {
            // A response must never revoke its own leaf.
            if Double(minimumNotBefore) > leaf.notBefore {
                verification.ignoredMinimumNotBefore = true
            } else {
                floorStore.store(minimumNotBefore, forKey: Self.leafFloorKey(anchorKey))
            }
        }
        return verification
    }

    static func defaultPort(_ scheme: String) -> Int { scheme == "https" ? 443 : 80 }

    static func verifyChild(_ child: FlagsSigningCertificate, parent: FlagsSigningCertificate) throws {
        try child.validateLink(to: parent)
        do {
            try verifySignature(child.signature, bytes: child.tbs, key: parent.publicKey)
        } catch FlagsSigningError.invalidSignature {
            // A certificate that its issuer did not sign is a chain failure, as in the browser verifier.
            throw FlagsSigningError.invalidCertificate
        }
    }

    static func verifySignature(_ signature: Data, bytes: Data, key: Data) throws {
        try FlagsSigningCertificate.validateSignature(signature)
        guard let publicKey = try? P256.Signing.PublicKey(x963Representation: key),
            let parsed = try? P256.Signing.ECDSASignature(derRepresentation: signature),
            publicKey.isValidSignature(parsed, for: bytes)
        else {
            throw FlagsSigningError.invalidSignature
        }
    }

    static func seconds(_ string: String) throws -> UInt64 {
        guard !string.isEmpty, string.utf8.count <= 16, string.utf8.allSatisfy({ (48...57).contains($0) }),
            string == "0" || !string.hasPrefix("0"), let value = UInt64(string), value <= 9_007_199_254_740_991
        else {
            throw FlagsSigningError.invalidProof
        }
        return value
    }

    static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    static func appendInteger<T: FixedWidthInteger>(_ value: T, to output: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { output.append(contentsOf: $0) }
    }
}

// MARK: - Experimental: the libdd-rc verify core

extension FlagsResponseVerifier {
    /// The chain rules (rule 8), then `beforeSignature`, then the leaf signature over `message` (rule 11). `message`
    /// and `signature` are `nil` for a chain-only check. `configuration.verifierImplementation` selects the verifier.
    func checkChainAndSignature(
        leafDER: Data,
        intermediateDERs: [Data],
        roots: [Data],
        expectedHost: String,
        issuedAt: UInt64,
        expiresAt: UInt64,
        at seconds: TimeInterval,
        message: Data?,
        signature: Data?,
        beforeSignature: () throws -> Void = {}
    ) throws -> VerifiedChain {
        switch configuration.verifierImplementation {
        case .native:
            let chain = try checkChain(
                leafDER: leafDER,
                intermediateDERs: intermediateDERs,
                roots: roots,
                expectedHost: expectedHost,
                issuedAt: issuedAt,
                expiresAt: expiresAt,
                at: seconds
            )
            try beforeSignature()
            if let message, let signature {
                try Self.verifyRawSignature(signature, message: message, key: chain.leaf.publicKey)
            }
            return chain
        case .rust:
            let (chain, signatureIsValid) = try checkChainWithRustCore(
                leafDER: leafDER,
                intermediateDERs: intermediateDERs,
                roots: roots,
                expectedHost: expectedHost,
                issuedAt: issuedAt,
                expiresAt: expiresAt,
                at: seconds,
                message: message,
                signature: signature
            )
            try beforeSignature()
            if let signature {
                try Self.checkRawSignatureEncoding(signature)
                guard signatureIsValid else {
                    throw FlagsSigningRuleFailure(.invalidSignature, "signature-mismatch")
                }
            }
            return chain
        }
    }

    /// The rules of the RC certificate profile that the Rust core does not check run in Swift, in the order of
    /// `checkChain`:
    /// - Before the core: the certificate profiles (`FlagsSigningCertificate`) and the chain links (issuer name,
    ///   key identifiers, the validity of each certificate inside its issuer).
    /// - The core: the chain signatures, basicConstraints and pathLen of the intermediates, EKU, nameConstraints,
    ///   the SAN host, the validity of the leaf and the intermediates at `seconds`, and the leaf signature.
    /// - After the core: the root pathLen and validity window, the leaf lifetime, and the `created` and `expires`
    ///   time rules for each certificate.
    func checkChainWithRustCore(
        leafDER: Data,
        intermediateDERs: [Data],
        roots: [Data],
        expectedHost: String,
        issuedAt: UInt64,
        expiresAt: UInt64,
        at seconds: TimeInterval,
        message: Data?,
        signature: Data?
    ) throws -> (VerifiedChain, signatureIsValid: Bool) {
        guard let entry = FlagsRustVerifyCore.entry else {
            throw FlagsSigningError.unavailableCrypto
        }
        let leaf = try FlagsSigningCertificate(der: leafDER, role: .leaf)
        let intermediates = try intermediateDERs.map { try FlagsSigningCertificate(der: $0, role: .intermediate) }
        guard let last = intermediates.last else {
            throw FlagsSigningError.invalidProof
        }
        var child = leaf
        for intermediate in intermediates {
            try child.validateLink(to: intermediate)
            child = intermediate
        }
        let anchors = roots.filter { parsedRoots[$0] != nil }
        let kind = FlagsRustVerifyCore.verify(
            entry: entry,
            roots: anchors,
            certificates: [leafDER] + intermediateDERs,
            host: expectedHost.lowercased(),
            now: Int64(seconds.rounded(.down)),
            message: message ?? Data(),
            certificateID: leaf.subjectKeyID ?? Data(),
            signature: signature ?? Data()
        )
        switch kind.code {
        case FlagsRustVerifyCore.accepted, FlagsRustVerifyCore.signature:
            break
        case FlagsRustVerifyCore.certExpired, FlagsRustVerifyCore.certFutureValidity:
            throw FlagsSigningError.expiredProof
        case FlagsRustVerifyCore.leafNameMismatch:
            throw FlagsSigningRuleFailure(.invalidCertificate, "leaf-site-host")
        case FlagsRustVerifyCore.chainNameConstraint:
            throw FlagsSigningRuleFailure(.invalidCertificate, "name-constraints-permitted")
        case FlagsRustVerifyCore.chainBuild, FlagsRustVerifyCore.chainBuildingMismatch:
            if let failure = roots.lazy.compactMap({ self.rootFailures[$0] }).first {
                throw failure
            }
            throw FlagsSigningError.invalidCertificate
        case FlagsRustVerifyCore.invalidArgument:
            throw FlagsSigningError.unavailableCrypto
        default:
            throw FlagsSigningError.invalidCertificate
        }
        // The core accepted the chain to one of `anchors`. Select it with the same rules as `checkChain`.
        var anchor: Data?
        var issuerOutsideWindow = false
        for data in anchors {
            guard let root = parsedRoots[data],
                root.pathLength.map({ $0 >= intermediates.count }) ?? true,
                (try? last.validateLink(to: root)) != nil
            else { continue }
            guard root.notBefore <= seconds, seconds < root.notAfter,
                Double(issuedAt) >= root.notBefore, Double(expiresAt) <= root.notAfter
            else {
                issuerOutsideWindow = true
                continue
            }
            anchor = data
            break
        }
        guard let anchor else {
            throw issuerOutsideWindow ? FlagsSigningError.expiredProof : FlagsSigningError.invalidCertificate
        }
        guard Self.isAllowedLeafLifetime(notBefore: leaf.notBefore, notAfter: leaf.notAfter) else {
            throw FlagsSigningError.invalidCertificate
        }
        for certificate in [leaf] + intermediates {
            guard certificate.notBefore <= seconds, seconds < certificate.notAfter,
                Double(issuedAt) >= certificate.notBefore, Double(expiresAt) <= certificate.notAfter
            else {
                throw FlagsSigningError.expiredProof
            }
        }
        return (VerifiedChain(leaf: leaf, anchor: anchor), kind.code == FlagsRustVerifyCore.accepted && kind.messageWasChecked)
    }
}

/// Experimental. The C entry point `dd_verify` of the libdd-rc no_std verify core (`ddrc-webpki`, option A). See
/// `DatadogFlags/RustVerifier/README.md`. DatadogFlags finds the symbol at run time, so it has no link dependency on
/// the core. The host crypto callback uses CryptoKit, ECDSA P-256 with SHA-256.
internal enum FlagsRustVerifyCore {
    typealias Callback = @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int
    ) -> Bool
    typealias Entry = @convention(c) (
        UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, Int64,
        UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, Callback?, UnsafeMutableRawPointer?
    ) -> Int32

    /// The `Kind` numbers of `ddrc-thin` that the SDK maps. Other numbers are `invalid-certificate`.
    static let accepted: Int32 = 0
    static let chainBuild: Int32 = 3
    static let certExpired: Int32 = 8
    static let certFutureValidity: Int32 = 9
    static let leafNameMismatch: Int32 = 10
    static let chainNameConstraint: Int32 = 11
    static let chainBuildingMismatch: Int32 = 14
    static let signature: Int32 = 17
    static let invalidArgument: Int32 = 18

    static let symbol = "dd_verify"

    /// `dd_verify`, or `nil` when the app does not link the core. `RTLD_DEFAULT` is `(void *)-2` on Darwin.
    static let entry: Entry? = {
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbol) else {
            return nil
        }
        return unsafeBitCast(address, to: Entry.self)
    }()

    /// The state of one call. The core calls `callback` on the calling thread only, during `dd_verify`.
    final class Call {
        let message: UnsafeRawPointer?
        let messageCount: Int
        var messageWasChecked = false

        init(message: UnsafeRawPointer?, messageCount: Int) {
            self.message = message
            self.messageCount = messageCount
        }
    }

    /// A certificate signature is ASN.1 DER. The leaf signature over the message is raw `r || s` (RFC 9421).
    static let callback: Callback = { context, _, key, keyCount, message, messageCount, signature, signatureCount in
        guard let context, let key, let signature else {
            return false
        }
        let call = Unmanaged<Call>.fromOpaque(context).takeUnretainedValue()
        let keyData = Data(bytes: key, count: keyCount)
        let messageData = message.map { Data(bytes: $0, count: messageCount) } ?? Data()
        let signatureData = Data(bytes: signature, count: signatureCount)
        let isMessage = UnsafeRawPointer(message) == call.message || (call.messageCount == 0 && messageCount == 0)
        if isMessage {
            call.messageWasChecked = true
            guard let publicKey = try? P256.Signing.PublicKey(x963Representation: keyData),
                let parsed = try? P256.Signing.ECDSASignature(rawRepresentation: signatureData)
            else {
                return false
            }
            return publicKey.isValidSignature(parsed, for: messageData)
        }
        return (try? FlagsResponseVerifier.verifySignature(signatureData, bytes: messageData, key: keyData)) != nil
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

    /// `rc.x509.signature.v1.DetachedSignature { bytes cert_id = 1; bytes signature = 2; }`. The core requires a
    /// signature of 1 to 120 bytes. A signature outside this range is replaced, and Swift rejects it later with
    /// its own rule code.
    static func envelope(certificateID: Data, signature: Data) -> Data {
        let signature = (1...120).contains(signature.count) ? signature : Data(repeating: 0, count: 64)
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
    ) -> (code: Int32, messageWasChecked: Bool) {
        let rootList = [UInt8](certificateList(roots))
        let certificateBytes = [UInt8](certificateList(certificates))
        let hostBytes = [UInt8](host.utf8)
        let messageBytes = [UInt8](message)
        let envelopeBytes = [UInt8](envelope(certificateID: certificateID, signature: signature))
        return messageBytes.withUnsafeBufferPointer { messagePointer in
            let call = Call(message: messagePointer.baseAddress.map(UnsafeRawPointer.init), messageCount: messageBytes.count)
            let context = Unmanaged.passUnretained(call).toOpaque()
            let code = withExtendedLifetime(call) {
                entry(
                    rootList,
                    rootList.count,
                    certificateBytes,
                    certificateBytes.count,
                    hostBytes,
                    hostBytes.count,
                    now,
                    messagePointer.baseAddress,
                    messageBytes.count,
                    envelopeBytes,
                    envelopeBytes.count,
                    callback,
                    context
                )
            }
            return (code, call.messageWasChecked)
        }
    }
}
