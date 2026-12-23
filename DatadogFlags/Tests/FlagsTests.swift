/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogFlags

final class FlagsTests: XCTestCase {
    func testDefaultConfiguration() {
        // Given
        let config = Flags.Configuration()

        // Then
        XCTAssertNil(config.customExposureEndpoint)
        XCTAssertEqual(config.initializationTimeout, 5)
        XCTAssertNil(config.flagSelection)
        XCTAssertEqual(config.experimentalResponseSigning.mode, .off)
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

    func testInitializerWithoutResponseSigningKeepsEveryValue() throws {
        // Given
        let flagsEndpoint = try XCTUnwrap(URL(string: "https://flags.example.com"))
        let exposureEndpoint = try XCTUnwrap(URL(string: "https://exposures.example.com"))
        let evaluationEndpoint = try XCTUnwrap(URL(string: "https://evaluations.example.com"))
        let flagSelection = Flags.FlagSelection(tags: ["mobile"], keyPatterns: ["checkout.*"])

        // When
        // A reference by full name never fills in default arguments, so it binds only to the 3.24.0 13-parameter initializer.
        let makeConfiguration: (Bool, URL?, [String: String]?, TimeInterval?, URL?, Bool, URL?, Bool, TimeInterval, Bool, Flags.FlagSelection?, TimeInterval?, TimeInterval?) -> Flags.Configuration =
            Flags.Configuration.init(gracefulModeEnabled:customFlagsEndpoint:customFlagsHeaders:initializationTimeout:customExposureEndpoint:trackExposures:customEvaluationEndpoint:trackEvaluations:evaluationFlushInterval:rumIntegrationEnabled:flagSelection:staleAfter:expireAfter:)
        let config = makeConfiguration(false, flagsEndpoint, ["key": "value"], 2.5, exposureEndpoint, false, evaluationEndpoint, false, 30, false, flagSelection, 60, 120)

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
        XCTAssertEqual(config.flagSelection?.tags, ["mobile"])
        XCTAssertEqual(config.flagSelection?.keyPatterns, ["checkout.*"])
        XCTAssertEqual(config.staleAfter, 60)
        XCTAssertEqual(config.expireAfter, 120)
        XCTAssertEqual(config.experimentalResponseSigning.mode, .off)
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
            Flags.enable(
                with: .init(
                    customFlagsEndpoint: URL(string: "https://preview.ff-cdn.datad0g.com/precompute-assignments"),
                    trackEvaluations: false,
                    experimentalResponseSigning: .init(mode: mode)
                ),
                in: core
            )
            // Keep only the fetcher/client, not a copy of the feature that owns the lifetime marker.
            let fetcher = try XCTUnwrap(
                core.get(feature: FlagsFeature.self)?.flagAssignmentsFetcher as? FlagAssignmentsFetcher
            )
            XCTAssertEqual(fetcher.responseSigningMode, mode)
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

    /// `required` on a custom endpoint fails closed through the public API: no request, a typed reason, defaults.
    func testRequiredSigningOnACustomEndpointFailsClosedThroughThePublicAPI() throws {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let core = DatadogCoreProxy()
        defer { try? core.flushAndTearDown() }
        Flags.enable(
            with: .init(
                customFlagsEndpoint: URL(string: "https://flags-proxy.example.test/precompute-assignments"),
                trackExposures: false,
                trackEvaluations: false,
                rumIntegrationEnabled: false,
                experimentalResponseSigning: .init(mode: .required)
            ),
            in: core
        )
        XCTAssertTrue(dd.logger.errorMessages.contains { $0.contains("Remove `required`, or use `observe`.") })

        let client = FlagsClient.create(in: core)
        let completed = expectation(description: "context update completes")
        var result: Result<Void, FlagsError>?
        client.setEvaluationContext(.init(targetingKey: "user")) {
            result = $0
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
        guard case .failure(.responseSigningFailed(reason: .unsupportedSite))? = result else {
            return XCTFail("expected responseSigningFailed(unsupported-site), got \(String(describing: result))")
        }
        XCTAssertEqual(client.state.currentState, .error)
        XCTAssertTrue(client.getBooleanValue(key: "flag", defaultValue: true))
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
}
