/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// The exposure cache of ``FlagsTracker``. It follows the browser SDK's rule for repeat exposures.
///
/// - It holds up to 50,000 entries and evicts the least recently used one. Repeats and new entries both count as use.
/// - It survives restarts in the data store of `FlagsExposureCacheFeature`. It saves `saveDelay` after a new entry,
///   and on flush.
///   A repeat that changes the order of use does not start a save: the next save keeps the new order.
/// - It saves only under `.granted` tracking consent. Under `.pending`, the core can still delete the exposure events,
///   and under `.notGranted` it drops them. So a restart never keeps an exposure that the SDK did not send.
/// - It follows the consent rule of the `FlagsClient` caches: it deduplicates under every consent, and it drops its
///   entries when consent changes from `.notGranted` to `.pending` or `.granted`.
/// - `Datadog.clearAllData()` clears it, in memory and in the data store.
/// - It is scoped like the browser's cache, by site, client token, exposure endpoint, env, service and source.
///   Entries saved under another scope are not loaded.
///
/// The `FlagsClient` path keeps its own in-memory cache, `ExposureTracker`.
internal final class PersistentExposureCache {
    enum Constants {
        /// The browser SDK's limit.
        static let capacity = 50_000
        static let storageKey = "flags-exposure-cache"
        static let storageVersion: DataStoreKeyVersion = 1
        static let saveDelay: TimeInterval = 1
        static let readTimeout: TimeInterval = 0.1
    }

    private enum Phase {
        case notLoaded
        case loading
        case loaded(scope: ExposureDigest)
    }

    private struct State {
        var entries: ExposureLRU
        var phase: Phase = .notLoaded
        var trackingConsent: TrackingConsent
        var hasUnsavedChanges = false
        var isSaveScheduled = false
        var stopsWaitingForLoad = false
        /// Set by a clear before the read finishes: the read can return the entries saved before the clear.
        var dropsSavedEntries = false
        var loadCompletions: [() -> Void] = []
    }

    private let featureScope: any FeatureScope
    private let exposureEndpoint: URL?
    private let capacity: Int
    private let saveDelay: TimeInterval
    private let readTimeout: TimeInterval
    private let loadGroup = DispatchGroup()
    private let saveQueue = DispatchQueue(
        label: "com.datadoghq.ios-sdk-flags-exposure-cache",
        autoreleaseFrequency: .workItem,
        target: .global(qos: .utility)
    )

    @ReadWriteLock
    private var state: State

    /// - Parameters:
    ///   - exposureEndpoint: The custom exposure endpoint, part of the scope as the browser's proxy is.
    ///   - trackingConsent: The consent until the first `update(trackingConsent:)`.
    init(
        featureScope: any FeatureScope,
        exposureEndpoint: URL?,
        trackingConsent: TrackingConsent = .pending,
        capacity: Int = Constants.capacity,
        saveDelay: TimeInterval = Constants.saveDelay,
        readTimeout: TimeInterval = Constants.readTimeout
    ) {
        self.featureScope = featureScope
        self.exposureEndpoint = exposureEndpoint
        self.capacity = capacity
        self.saveDelay = saveDelay
        self.readTimeout = readTimeout
        self.state = State(entries: ExposureLRU(capacity: capacity), trackingConsent: trackingConsent)
    }

    /// Starts reading the saved entries, once. `completion` runs on a background queue after the read.
    /// If the SDK stops before the read finishes, `completion` does not run.
    func load(completion: (() -> Void)? = nil) {
        var startsLoading = false
        var isLoaded = false
        _state.mutate { state in
            switch state.phase {
            case .notLoaded:
                state.phase = .loading
                startsLoading = true
                loadGroup.enter()
                completion.map { state.loadCompletions.append($0) }
            case .loading:
                completion.map { state.loadCompletions.append($0) }
            case .loaded:
                isLoaded = true
            }
        }
        if isLoaded, let completion {
            DispatchQueue.global(qos: .utility).async(execute: completion)
        }
        guard startsLoading else {
            return
        }

        featureScope.context { [weak self] context in
            guard let self else {
                return
            }
            let scope = Self.scope(of: context, exposureEndpoint: self.exposureEndpoint)
            self.featureScope.dataStore.value(forKey: Constants.storageKey) { [weak self] result in
                self?.finishLoading(result, scope: scope)
            }
        }
    }

    /// Records the exposure. Returns `true` for a new exposure: the cache held no entry for this flag and subject,
    /// or an entry with another assignment or configuration. Returns `false` for a repeat.
    ///
    /// Before the saved entries load, this waits for them, up to `readTimeout`. After a wait times out, calls do not wait.
    func admit(_ entry: ExposureCacheEntry) -> Bool {
        load()
        waitForLoad()

        var isNew = false
        _state.mutate { state in
            let wasNewest = state.entries.newestKey == entry.key
            guard state.entries.value(forKey: entry.key) != entry.value else {
                // A repeat that moved the entry changes the order to save. The next save or flush keeps it.
                if !wasNewest {
                    state.hasUnsavedChanges = true
                }
                return
            }
            isNew = true
            state.entries.set(entry.value, forKey: entry.key)
            state.hasUnsavedChanges = true
            scheduleSave(&state)
        }
        return isNew
    }

    /// Queues a write of the unsaved changes in the data store now.
    func flush() {
        saveQueue.sync {
            save()
        }
    }

    /// Applies the tracking consent of the core.
    ///
    /// A change from `.notGranted` drops the entries, so the next evaluation sends each exposure again. Without it, an
    /// exposure evaluated under `.notGranted`, whose event the core dropped, would stay a repeat after consent is granted.
    /// Saved entries that are still loading are kept: the cache saved them under `.granted`, so their exposures were sent.
    func update(trackingConsent: TrackingConsent) {
        _state.mutate { state in
            if state.trackingConsent == .notGranted, trackingConsent != .notGranted {
                state.entries.removeAll()
                state.hasUnsavedChanges = true
            }
            state.trackingConsent = trackingConsent
            scheduleSave(&state)
        }
    }

    /// Drops the entries in memory. The core clears the data store after this call.
    ///
    /// It waits for a save in progress, so that save writes before the data store is cleared.
    /// A read in progress still completes, but without the entries saved before the clear.
    func clearAllData() {
        saveQueue.sync {
            _state.mutate { state in
                state.entries.removeAll()
                state.hasUnsavedChanges = false
                switch state.phase {
                case .notLoaded, .loading:
                    // A read can still run before the data store is cleared.
                    state.dropsSavedEntries = true
                case .loaded:
                    break
                }
            }
        }
    }

    // MARK: - Loading

    private func waitForLoad() {
        var shouldWait = false
        _state.mutate { state in
            if case .loading = state.phase {
                shouldWait = !state.stopsWaitingForLoad
            }
        }
        guard shouldWait, loadGroup.wait(timeout: .now() + readTimeout) == .timedOut else {
            return
        }
        // Keep evaluations fast when the read is slow: entries recorded now take precedence when it finishes.
        _state.mutate { $0.stopsWaitingForLoad = true }
    }

    private func finishLoading(_ result: DataStoreValueResult, scope: ExposureDigest) {
        let saved = savedEntries(in: result, scope: scope)
        var completions: [() -> Void] = []
        _state.mutate { state in
            // After a clear, the read can return the entries saved before it. The core deletes those from disk.
            let restored = state.dropsSavedEntries ? [] : saved.entries
            let needsRewrite = saved.needsRewrite && !state.dropsSavedEntries
            state.dropsSavedEntries = false
            // Entries recorded during the read are newer than the saved ones, as in the browser SDK.
            let recorded = Array(state.entries)
            state.entries.removeAll()
            restored.forEach { state.entries.set($0.value, forKey: $0.key) }
            recorded.forEach { state.entries.set($0.value, forKey: $0.key) }
            state.phase = .loaded(scope: scope)
            if !recorded.isEmpty || needsRewrite {
                state.hasUnsavedChanges = true
            }
            scheduleSave(&state)
            completions = state.loadCompletions
            state.loadCompletions = []
        }
        loadGroup.leave()
        for completion in completions {
            DispatchQueue.global(qos: .utility).async(execute: completion)
        }
    }

    private func savedEntries(
        in result: DataStoreValueResult,
        scope: ExposureDigest
    ) -> (entries: [ExposureCacheEntry], needsRewrite: Bool) {
        // The data store logs and reports read errors.
        guard case .value(let data, let version) = result, version == Constants.storageVersion else {
            return ([], false)
        }
        guard let saved = Self.decode(data) else {
            featureScope.telemetry.error("Failed to decode the Flags exposure cache")
            return ([], true)
        }
        // Entries of another scope stay saved until the next write replaces them.
        guard saved.scope == scope else {
            return ([], false)
        }
        return (saved.entries, saved.entries.count > capacity)
    }

    // MARK: - Saving

    private func scheduleSave(_ state: inout State) {
        // A save before the read finishes would replace the saved entries.
        guard case .loaded = state.phase, state.trackingConsent == .granted, state.hasUnsavedChanges, !state.isSaveScheduled else {
            return
        }
        state.isSaveScheduled = true
        saveQueue.asyncAfter(deadline: .now() + saveDelay) { [weak self] in
            self?.save()
        }
    }

    /// Runs on `saveQueue`.
    private func save() {
        var data: Data?
        _state.mutate { state in
            state.isSaveScheduled = false
            // Without `.granted` consent, the changes stay unsaved until consent is granted.
            guard state.hasUnsavedChanges, state.trackingConsent == .granted, case .loaded(let scope) = state.phase else {
                return
            }
            state.hasUnsavedChanges = false
            data = Self.encode(scope: scope, entries: state.entries)
        }
        guard let data else {
            return
        }
        featureScope.dataStore.setValue(data, forKey: Constants.storageKey, version: Constants.storageVersion)
    }

    // MARK: - Format

    /// The scope digest of the browser SDK's cache, without its RUM application ID. On iOS that ID exists only during a
    /// RUM session, so it would change the scope between launches, and iOS exposure events do not carry it.
    static func scope(of context: DatadogContext, exposureEndpoint: URL?) -> ExposureDigest {
        var scope = ExposureDigestBuilder(purpose: .scope)
        scope.append(string: context.site.rawValue)
        scope.append(string: context.clientToken)
        scope.append(optionalString: exposureEndpoint?.absoluteString)
        scope.append(string: context.env)
        scope.append(string: context.service)
        scope.append(string: context.source)
        return scope.finalize()
    }

    private static let digestSize = 16
    private static let entrySize = 2 * digestSize

    /// The scope digest, then each entry's key and value digests, from the least recently used.
    static func encode<Entries: Sequence>(scope: ExposureDigest, entries: Entries) -> Data where Entries.Element == ExposureCacheEntry {
        var data = Data()
        data.reserveCapacity(digestSize + entries.underestimatedCount * entrySize)
        append(scope, to: &data)
        for entry in entries {
            append(entry.key, to: &data)
            append(entry.value, to: &data)
        }
        return data
    }

    static func decode(_ data: Data) -> (scope: ExposureDigest, entries: [ExposureCacheEntry])? {
        guard data.count >= digestSize, (data.count - digestSize) % entrySize == 0 else {
            return nil
        }
        return data.withUnsafeBytes { bytes in
            let scope = digest(in: bytes, at: 0)
            var entries: [ExposureCacheEntry] = []
            entries.reserveCapacity((bytes.count - digestSize) / entrySize)
            var offset = digestSize
            while offset < bytes.count {
                entries.append(ExposureCacheEntry(key: digest(in: bytes, at: offset), value: digest(in: bytes, at: offset + digestSize)))
                offset += entrySize
            }
            return (scope, entries)
        }
    }

    private static func append(_ digest: ExposureDigest, to data: inout Data) {
        withUnsafeBytes(of: digest.high.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: digest.low.littleEndian) { data.append(contentsOf: $0) }
    }

    private static func digest(in bytes: UnsafeRawBufferPointer, at offset: Int) -> ExposureDigest {
        ExposureDigest(high: uint64(in: bytes, at: offset), low: uint64(in: bytes, at: offset + 8))
    }

    private static func uint64(in bytes: UnsafeRawBufferPointer, at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in (0..<8).reversed() {
            value = value << 8 | UInt64(bytes[offset + index])
        }
        return value
    }
}

/// Entries in least recently used order, with constant-time reads, writes and evictions.
/// It iterates from the least recently used entry.
///
/// A doubly linked list in an array, indexed by key: up to about 5 MB at the 50,000-entry limit.
internal struct ExposureLRU: Sequence {
    fileprivate struct Node {
        var key: ExposureDigest
        var value: ExposureDigest
        var older: Int32
        var newer: Int32
    }

    fileprivate static let none: Int32 = -1

    let capacity: Int
    private var nodes: [Node] = []
    private var indices: [ExposureDigest: Int32] = [:]
    private var oldest: Int32 = none
    private var newest: Int32 = none

    init(capacity: Int) {
        self.capacity = Swift.min(Swift.max(0, capacity), Int(Int32.max))
    }

    var count: Int { indices.count }

    /// The key of the most recently used entry.
    var newestKey: ExposureDigest? {
        newest == Self.none ? nil : nodes[Int(newest)].key
    }

    /// Returns the entry's value and marks the entry as the most recently used.
    mutating func value(forKey key: ExposureDigest) -> ExposureDigest? {
        guard let index = indices[key] else {
            return nil
        }
        moveToNewest(index)
        return nodes[Int(index)].value
    }

    /// Sets the entry as the most recently used. At capacity, a new key evicts the least recently used entry.
    mutating func set(_ value: ExposureDigest, forKey key: ExposureDigest) {
        if let index = indices[key] {
            nodes[Int(index)].value = value
            moveToNewest(index)
            return
        }
        guard capacity > 0 else {
            return
        }
        let node = Node(key: key, value: value, older: Self.none, newer: Self.none)
        let index: Int32
        if indices.count >= capacity {
            index = oldest
            unlink(index)
            indices[nodes[Int(index)].key] = nil
            nodes[Int(index)] = node
        } else {
            index = Int32(nodes.count)
            nodes.append(node)
        }
        indices[key] = index
        linkAsNewest(index)
    }

    struct Iterator: IteratorProtocol {
        fileprivate let nodes: [Node]
        fileprivate var index: Int32

        mutating func next() -> ExposureCacheEntry? {
            guard index != ExposureLRU.none else {
                return nil
            }
            let node = nodes[Int(index)]
            index = node.newer
            return ExposureCacheEntry(key: node.key, value: node.value)
        }
    }

    var underestimatedCount: Int { count }

    func makeIterator() -> Iterator {
        Iterator(nodes: nodes, index: oldest)
    }

    mutating func removeAll() {
        nodes.removeAll()
        indices.removeAll()
        oldest = Self.none
        newest = Self.none
    }

    private mutating func moveToNewest(_ index: Int32) {
        guard index != newest else {
            return
        }
        unlink(index)
        linkAsNewest(index)
    }

    private mutating func unlink(_ index: Int32) {
        let node = nodes[Int(index)]
        if node.older != Self.none {
            nodes[Int(node.older)].newer = node.newer
        } else {
            oldest = node.newer
        }
        if node.newer != Self.none {
            nodes[Int(node.newer)].older = node.older
        } else {
            newest = node.older
        }
    }

    private mutating func linkAsNewest(_ index: Int32) {
        nodes[Int(index)].older = newest
        nodes[Int(index)].newer = Self.none
        if newest != Self.none {
            nodes[Int(newest)].newer = index
        } else {
            oldest = index
        }
        newest = index
    }
}
