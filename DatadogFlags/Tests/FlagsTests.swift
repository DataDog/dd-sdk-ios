/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogCore

@_spi(Internal)
@testable import DatadogFlags

final class FlagsTests: XCTestCase {
    func testDefaultConfiguration() {
        // Given
        let config = Flags.Configuration()

        // Then
        XCTAssertNil(config.customExposureEndpoint)
        XCTAssertEqual(config.initializationTimeout, 5)
        XCTAssertNil(config.flagSelection)
    }

    func testConfigurationInitializerSetsInitializationTimeout() {
        // When
        let configured = Flags.Configuration(initializationTimeout: 2.5)
        let disabled = Flags.Configuration(initializationTimeout: nil)

        // Then
        XCTAssertEqual(configured.initializationTimeout, 2.5)
        XCTAssertNil(disabled.initializationTimeout)
    }

    func testInitializerWithoutFlagSelectionKeepsEveryValue() throws {
        // Given
        let flagsEndpoint = try XCTUnwrap(URL(string: "https://flags.example.com"))
        let exposureEndpoint = try XCTUnwrap(URL(string: "https://exposures.example.com"))
        let evaluationEndpoint = try XCTUnwrap(URL(string: "https://evaluations.example.com"))

        // When
        // A reference by full name never fills in default arguments, so it binds only to the 10-parameter initializer.
        let makeConfiguration: (Bool, URL?, [String: String]?, TimeInterval?, URL?, Bool, URL?, Bool, TimeInterval, Bool) -> Flags.Configuration =
            Flags.Configuration.init(gracefulModeEnabled:customFlagsEndpoint:customFlagsHeaders:initializationTimeout:customExposureEndpoint:trackExposures:customEvaluationEndpoint:trackEvaluations:evaluationFlushInterval:rumIntegrationEnabled:)
        let config = makeConfiguration(false, flagsEndpoint, ["key": "value"], 2.5, exposureEndpoint, false, evaluationEndpoint, false, 30, false)

        // Then
        XCTAssertFalse(config.gracefulModeEnabled)
        XCTAssertEqual(config.customFlagsEndpoint, flagsEndpoint)
        XCTAssertEqual(config.customFlagsHeaders, ["key": "value"])
        XCTAssertEqual(config.initializationTimeout, 2.5)
        XCTAssertEqual(config.customExposureEndpoint, exposureEndpoint)
        XCTAssertFalse(config.trackExposures)
        XCTAssertEqual(config.customEvaluationEndpoint, evaluationEndpoint)
        XCTAssertFalse(config.trackEvaluations)
        XCTAssertEqual(config.evaluationFlushInterval, 30)
        XCTAssertFalse(config.rumIntegrationEnabled)
        XCTAssertNil(config.flagSelection)
    }

    func testWhenNotEnabled() {
        // Given
        let core = FeatureRegistrationCoreMock()

        // When / Then
        XCTAssertNil(core.get(feature: FlagsFeature.self))
    }

    func testWhenEnabled() {
        // Given
        let core = FeatureRegistrationCoreMock()

        // When
        Flags.enable(in: core)

        // Then
        XCTAssertNotNil(core.get(feature: FlagsFeature.self))
    }

    func testCustomConfiguration() throws {
        // Given
        var config = Flags.Configuration()
        config.customFlagsEndpoint = .mockRandom()
        config.customFlagsHeaders = .mockRandom()
        config.initializationTimeout = 2.5
        config.customExposureEndpoint = .mockRandom()
        config.flagSelection = .init(tags: [" mobile ", "mobile"], keyPatterns: ["checkout.*"])
        let core = FeatureRegistrationCoreMock()

        // When
        Flags.enable(with: config, in: core)

        // Then
        let flags = try XCTUnwrap(core.get(feature: FlagsFeature.self))
        let flagAssignmentFetcher = try XCTUnwrap(flags.flagAssignmentsFetcher as? FlagAssignmentsFetcher)
        XCTAssertEqual(flags.performanceOverride?.maxObjectsInFile, 50)
        XCTAssertEqual(flagAssignmentFetcher.customEndpoint, config.customFlagsEndpoint)
        XCTAssertEqual(flagAssignmentFetcher.customHeaders, config.customFlagsHeaders)
        let expectedFlagSelection = CanonicalFlagSelection(tags: ["mobile"], keyPatterns: ["checkout.*"])
        XCTAssertEqual(flags.flagSelection, expectedFlagSelection)
        XCTAssertEqual(flagAssignmentFetcher.flagSelection, expectedFlagSelection)
        XCTAssertEqual(flags.initializationTimeout, config.initializationTimeout)
        let requestBuilder = try XCTUnwrap(flags.requestBuilder as? ExposureRequestBuilder)
        XCTAssertEqual(requestBuilder.customIntakeURL, config.customExposureEndpoint)
    }

    func testSigningFeatureStopInvalidatesRetainedClientAndFetcher() throws {
        for mode in [Flags.ResponseSigningMode.observe, .required] {
            let core = DatadogCoreProxy()
            var didStop = false
            defer { if !didStop { try? core.flushAndTearDown() } }
            var configuration = Flags.Configuration(
                customFlagsEndpoint: URL(string: "https://preview.ff-cdn.datad0g.com/precompute-assignments"),
                trackEvaluations: false
            )
            configuration.experimentalResponseSigning = .init(mode: mode)
            Flags.enable(with: configuration, in: core)
            // Keep only the fetcher/client, not a copy of the feature that owns the lifetime marker.
            let fetcher = try XCTUnwrap(
                core.get(feature: FlagsFeature.self)?.flagAssignmentsFetcher as? FlagAssignmentsFetcher
            )
            let retainedClient = FlagsClient.create(in: core)
            let scoped = expectation(description: "scope established")
            fetcher.resolveResponseSigningCacheScope { scope in
                XCTAssertNotNil(scope)
                scoped.fulfill()
            }
            wait(for: [scoped], timeout: 2)
            try core.flushAndTearDown()
            didStop = true
            XCTAssertNil(fetcher.responseSigningCacheScope)
            XCTAssertNil(fetcher.updateResponseSigningCacheScope(core.context))
            XCTAssertFalse(retainedClient.getBooleanValue(key: "flag", defaultValue: false))
            let rejected = expectation(description: "retained client cannot fetch after stop")
            retainedClient.setEvaluationContext(.init(targetingKey: "after-stop")) { result in
                guard case .failure(.clientNotInitialized) = result else {
                    XCTFail("retained client restarted a stopped signing feature")
                    rejected.fulfill()
                    return
                }
                rejected.fulfill()
            }
            wait(for: [rejected], timeout: 2)
        }
    }

    func testDroppedFlagSelectionIsReportedOnceWhenTheFeatureIsEnabledAndIsNotSent() throws {
        // Given
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let featureScope = FeatureScopeMock()

        // When
        let flags = FlagsFeature(
            configuration: .init(trackEvaluations: false, flagSelection: .init(tags: (1...32).map { "v\($0)" })),
            featureScope: featureScope,
            core: FeatureRegistrationCoreMock()
        )

        // Then
        // Fetches and clients use this resolved value, so they send no selection and do not report the drop again.
        XCTAssertNil(flags.flagSelection)
        XCTAssertNil(try XCTUnwrap(flags.flagAssignmentsFetcher as? FlagAssignmentsFetcher).flagSelection)
        XCTAssertEqual(dd.logger.errorMessages.count, 1)
        XCTAssertEqual(featureScope.telemetryMock.messages.count, 1)
    }

    func testFlushFlushesRegisteredClients() throws {
        // Given
        let core = FeatureRegistrationCoreMock()
        Flags.enable(in: core)
        let flags = try XCTUnwrap(core.get(feature: FlagsFeature.self))
        let repository = FlagsRepositoryMock()
        let client = FlagsClient(
            repository: repository,
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
        flags.clientRegistry.register(client, named: "client")

        // When
        flags.flush()

        // Then
        XCTAssertEqual(repository.flushCallsCount, 1)
    }

    // MARK: - Clear All Data

    // These tests use a real `DatadogCore` and real files, so they cover the full path from
    // `DatadogCore.clearAllData()` to the Flags data store on disk.

    func testClearAllDataDeletesCachedFlagsFromDisk() throws {
        let directory = try makeCoreDirectory()
        defer { try? deleteCoreDirectory(directory) }
        let clientName = "client"

        // Given
        let core1 = createCore(in: directory)
        let client1 = try enableFlagsAndCreateClient(named: clientName, in: core1, servingVariationFor: { $0.targetingKey })
        try setEvaluationContext(.init(targetingKey: "user-a"), on: client1)
        core1.flush()
        XCTAssertEqual(try flagsDataStoreFileNames(in: core1), [clientName])
        core1.flushAndTearDown()

        // The next launch loads the cached assignments, so the cache is real before it is cleared:
        let core2 = createCore(in: directory)
        let client2 = try enableFlagsAndCreateClient(named: clientName, in: core2)
        XCTAssertEqual(client2.getStringDetails(key: "flag", defaultValue: "default").value, "user-a")
        XCTAssertEqual(cachedFlagsData(forClientNamed: clientName, in: core2)?.context.targetingKey, "user-a")

        // When
        core2.clearAllData()
        core2.flush()

        // Then
        XCTAssertEqual(try flagsDataStoreFileNames(in: core2), [])
        XCTAssertNil(cachedFlagsData(forClientNamed: clientName, in: core2))
        core2.flushAndTearDown()

        // The next launch has no cached assignments:
        let core3 = createCore(in: directory)
        defer { core3.flushAndTearDown() }
        let client3 = try enableFlagsAndCreateClient(named: clientName, in: core3)
        let details = client3.getStringDetails(key: "flag", defaultValue: "default")
        XCTAssertEqual(details.value, "default")
        XCTAssertEqual(details.error, .providerNotReady)
        XCTAssertNil(cachedFlagsData(forClientNamed: clientName, in: core3))
    }

    func testNewEvaluationContextReplacesTheCachedFlagsOfTheClient() throws {
        let directory = try makeCoreDirectory()
        defer { try? deleteCoreDirectory(directory) }
        let clientName = "client"

        // Given
        let core = createCore(in: directory)
        defer { core.flushAndTearDown() }
        let client = try enableFlagsAndCreateClient(named: clientName, in: core, servingVariationFor: { $0.targetingKey })
        try setEvaluationContext(.init(targetingKey: "user-a"), on: client)
        core.flush()
        XCTAssertEqual(cachedFlagsData(forClientNamed: clientName, in: core)?.context.targetingKey, "user-a")

        // When
        try setEvaluationContext(.init(targetingKey: "user-b"), on: client)
        core.flush()

        // Then
        XCTAssertEqual(try flagsDataStoreFileNames(in: core), [clientName])
        let cached = try XCTUnwrap(cachedFlagsData(forClientNamed: clientName, in: core))
        XCTAssertEqual(cached.context.targetingKey, "user-b")
        XCTAssertEqual(cached.flags["flag"]?.variation, .string("user-b"))
        XCTAssertEqual(client.getStringDetails(key: "flag", defaultValue: "default").value, "user-b")
    }

    // MARK: - Clear All Data Helpers

    private func makeCoreDirectory() throws -> CoreDirectory {
        let directory = CoreDirectory(
            osDirectory: Directory(url: obtainUniqueTemporaryDirectory()),
            coreDirectory: Directory(url: obtainUniqueTemporaryDirectory())
        )
        try FileManager.default.createDirectory(at: directory.osDirectory.url, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.coreDirectory.url, withIntermediateDirectories: true)
        return directory
    }

    private func deleteCoreDirectory(_ directory: CoreDirectory) throws {
        try FileManager.default.removeItem(at: directory.osDirectory.url)
        try FileManager.default.removeItem(at: directory.coreDirectory.url)
    }

    private func createCore(in directory: CoreDirectory) -> DatadogCore {
        DatadogCore(
            directory: directory,
            dateProvider: SystemDateProvider(),
            initialConsent: .granted,
            performance: .mockAny(),
            httpClient: HTTPClientMock(),
            encryption: nil,
            contextProvider: .mockWith(context: .mockWith(trackingConsent: .granted)),
            applicationVersion: .mockAny(),
            maxBatchesPerUpload: .mockRandom(min: 1, max: 100),
            backgroundTasksEnabled: .mockAny()
        )
    }

    /// Enables Flags in `core` and creates a client. If `variation` is `nil`, assignment requests do not complete.
    private func enableFlagsAndCreateClient(
        named name: String,
        in core: DatadogCore,
        servingVariationFor variation: ((FlagsEvaluationContext) -> String)? = nil
    ) throws -> FlagsClientProtocol {
        let fetcher = FlagAssignmentsFetcherMock { context, completion in
            guard let variation else {
                return
            }
            let assignment = FlagAssignment(
                allocationKey: "allocation",
                variationKey: "variant",
                variation: .string(variation(context)),
                reason: "TARGETING_MATCH",
                doLog: false
            )
            completion(.success(FlagAssignmentsResponse(flags: ["flag": assignment])))
        }
        try Flags.enableOrThrow(
            with: .init(trackExposures: false, trackEvaluations: false),
            in: core,
            flagAssignmentsFetcher: fetcher
        )
        return FlagsClient.create(name: name, in: core)
    }

    private func setEvaluationContext(_ context: FlagsEvaluationContext, on client: FlagsClientProtocol) throws {
        let completed = expectation(description: "evaluation context set")
        var result: Result<Void, FlagsError>?
        client.setEvaluationContext(context) {
            result = $0
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        try XCTUnwrap(result).get()
    }

    private func flagsDataStoreFileNames(in core: DatadogCore) throws -> [String] {
        let path = core.directory.getDataStorePath(forFeatureNamed: FlagsFeature.name)
        guard let directory = try core.directory.coreDirectory.subdirectoryIfExists(path: path) else {
            return []
        }
        return try directory.files().map { $0.name }
    }

    private func cachedFlagsData(forClientNamed name: String, in core: DatadogCore) -> FlagsData? {
        var flagsData: FlagsData?
        core.scope(for: FlagsFeature.self).flagsDataStore.flagsData(forClientNamed: name) { flagsData = $0 }
        core.flush()
        return flagsData
    }
}
