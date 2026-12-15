/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal

@_spi(Internal)
@testable import DatadogFlags

final class FlagsTrackerTests: XCTestCase {
    /// Far from every evaluation date, so a test fails if an event takes the current date.
    private let now = Date(timeIntervalSince1970: 1_000)
    private static let evaluatedAt = Date(timeIntervalSince1970: 1_700_000_000.123)
    private static let subject = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["plan": .string("pro")])
    private let evaluatedAt = FlagsTrackerTests.evaluatedAt
    private let subject = FlagsTrackerTests.subject
    private let featureScope = FeatureScopeMock()
    private let evaluationScope = FeatureScopeMock()

    // MARK: - Exposures

    func testANewExposureIsSentWithTheEvaluationDate() throws {
        featureScope.contextMock.serverTimeOffset = 2.5
        let tracker = makeTracker()

        let decision = tracker.sendFlagExposure(evaluation())

        XCTAssertEqual(decision, FlagExposureDecision(isExposure: true, isCacheHit: false, targetingKey: "user-1", features: [:]))
        XCTAssertTrue(decision.shouldSend)
        XCTAssertEqual(
            exposures(),
            [
                ExposureEvent(
                    timestamp: evaluatedAt.addingTimeInterval(2.5).timeIntervalSince1970.dd.toInt64Milliseconds,
                    allocation: .init(key: "allocation"),
                    flag: .init(key: "flag"),
                    variant: .init(key: "variant"),
                    serialID: 3,
                    subject: .init(id: "user-1", attributes: ["plan": .string("pro")])
                )
            ]
        )
    }

    func testTheSameExposureIsARepeat() {
        let tracker = makeTracker()

        XCTAssertTrue(tracker.sendFlagExposure(evaluation()).shouldSend)
        let repeated = tracker.sendFlagExposure(evaluation(evaluatedAt: evaluatedAt.addingTimeInterval(60)))

        XCTAssertEqual(repeated, FlagExposureDecision(isExposure: true, isCacheHit: true, targetingKey: "user-1", features: [:]))
        XCTAssertFalse(repeated.shouldSend)
        XCTAssertEqual(exposures().count, 1)
    }

    func testAnAttributeChangeIsANewExposure() {
        let tracker = makeTracker()
        XCTAssertTrue(tracker.sendFlagExposure(evaluation()).shouldSend)

        let changed = tracker.sendFlagExposure(evaluation(context: .init(targetingKey: "user-1", attributes: ["plan": .string("team")])))

        XCTAssertTrue(changed.shouldSend)
        XCTAssertEqual(exposures().map(\.subject.attributes), [["plan": .string("pro")], ["plan": .string("team")]])
        XCTAssertFalse(tracker.sendFlagExposure(evaluation()).shouldSend, "The first attributes are still cached")
    }

    func testAConfigurationChangeIsANewExposure() {
        let tracker = makeTracker()
        XCTAssertTrue(tracker.sendFlagExposure(evaluation(configurationID: "configuration-1")).shouldSend)

        XCTAssertTrue(tracker.sendFlagExposure(evaluation(configurationID: "configuration-2")).shouldSend)
        XCTAssertFalse(tracker.sendFlagExposure(evaluation(configurationID: "configuration-2")).shouldSend)
        XCTAssertEqual(exposures().count, 2)
    }

    func testAnAssignmentChangeIsANewExposure() {
        let tracker = makeTracker()
        var otherVariant = assignment()
        otherVariant.variationKey = "other"
        var otherSerialID = assignment()
        otherSerialID.serialID = 4

        XCTAssertTrue(tracker.sendFlagExposure(evaluation()).shouldSend)
        XCTAssertTrue(tracker.sendFlagExposure(evaluation(assignment: otherVariant)).shouldSend)
        XCTAssertTrue(tracker.sendFlagExposure(evaluation(assignment: otherSerialID)).shouldSend)
        XCTAssertEqual(exposures().map(\.variant.key), ["variant", "other", "variant"])
    }

    func testTheAssignmentTokenIsNotPartOfTheExposure() {
        let tracker = makeTracker()
        let withToken = FlagsEvaluationContext(
            targetingKey: "user-1",
            attributes: ["plan": .string("pro"), "dd_assignment_token": .string("token-1")]
        )
        var otherToken = withToken.attributes
        otherToken["dd_assignment_token"] = .string("token-2")

        XCTAssertTrue(tracker.sendFlagExposure(evaluation(context: withToken)).shouldSend)
        XCTAssertFalse(tracker.sendFlagExposure(evaluation(context: .init(targetingKey: "user-1", attributes: otherToken))).shouldSend)
        XCTAssertFalse(tracker.sendFlagExposure(evaluation()).shouldSend)
        XCTAssertEqual(exposures().map(\.subject.attributes), [["plan": .string("pro")]])
    }

    func testTheDecisionCarriesHookFeaturesAndTheEventCarriesExposureFeatures() throws {
        let tracker = makeTracker()
        var assignment = assignment()
        assignment.features = [
            SplitFeature(key: "holdout.key", value: .string("h1"), destinations: ["HOOK", "EXPOSURE"]),
            SplitFeature(key: "hook.only", value: .bool(true), destinations: ["HOOK"]),
            SplitFeature(key: "exposure.only", value: .double(2), destinations: ["EXPOSURE"])
        ]

        let decision = tracker.sendFlagExposure(evaluation(assignment: assignment))

        XCTAssertEqual(decision.features, ["holdout.key": .string("h1"), "hook.only": .bool(true)])
        XCTAssertEqual(try XCTUnwrap(exposures().first).features, ["holdout.key": .string("h1"), "exposure.only": .double(2)])
    }

    func testOnlySuccessfulExperimentEvaluationsWithASubjectAreExposures() {
        let tracker = makeTracker()
        var noLog = assignment()
        noLog.doLog = false
        var blankAllocation = assignment()
        blankAllocation.allocationKey = " "
        var blankVariant = assignment()
        blankVariant.variationKey = ""
        var errorReason = assignment()
        errorReason.reason = "ERROR"

        let notExposures: [(String, FlagsTracker.Evaluation, String?)] = [
            ("doLog is false", evaluation(assignment: noLog), "user-1"),
            ("blank allocation", evaluation(assignment: blankAllocation), "user-1"),
            ("empty variant", evaluation(assignment: blankVariant), "user-1"),
            ("error code", evaluation(errorCode: "TYPE_MISMATCH"), "user-1"),
            ("error reason", evaluation(assignment: errorReason), "user-1"),
            ("no assignment", evaluation(assignment: nil, errorCode: "FLAG_NOT_FOUND"), "user-1"),
            ("no context", evaluation(context: nil), nil)
        ]

        for (name, evaluation, targetingKey) in notExposures {
            let decision = tracker.sendFlagExposure(evaluation)
            XCTAssertFalse(decision.isExposure, name)
            XCTAssertFalse(decision.isCacheHit, name)
            XCTAssertEqual(decision.targetingKey, targetingKey, name)
        }
        XCTAssertTrue(exposures().isEmpty)
    }

    func testAnEmptyTargetingKeyIsASubject() {
        let tracker = makeTracker()

        XCTAssertTrue(tracker.sendFlagExposure(evaluation(context: .init(targetingKey: ""))).shouldSend)
        XCTAssertEqual(exposures().map(\.subject.id), [""])
    }

    func testWithoutTrackExposuresTheCacheRecordsButNothingIsSent() {
        let tracker = makeTracker(sendsExposures: false)

        XCTAssertTrue(tracker.sendFlagExposure(evaluation()).shouldSend)
        XCTAssertFalse(tracker.sendFlagExposure(evaluation()).shouldSend, "The decision stays correct for the provider's hook")
        XCTAssertTrue(exposures().isEmpty)
    }

    func testExposuresSurviveARestart() {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeTracker(featureScope: FeatureScopeMock(dataStore: dataStore))
        XCTAssertTrue(beforeRestart.sendFlagExposure(evaluation()).shouldSend)
        beforeRestart.flush()

        let restartedScope = FeatureScopeMock(dataStore: dataStore)
        let afterRestart = makeTracker(featureScope: restartedScope)

        XCTAssertFalse(afterRestart.sendFlagExposure(evaluation()).shouldSend)
        XCTAssertTrue(restartedScope.eventsWritten(ofType: ExposureEvent.self).isEmpty)
    }

    // MARK: - Evaluation events

    func testEvaluationEventsTakeTheEvaluationDates() throws {
        let (tracker, aggregator) = makeTrackerAndAggregator()
        let later = evaluatedAt.addingTimeInterval(30)

        // Dates from callers can arrive out of order.
        tracker.sendFlagEvaluationEvent(evaluation(evaluatedAt: later))
        tracker.sendFlagEvaluationEvent(evaluation(evaluatedAt: evaluatedAt))
        aggregator?.sendEvaluations()

        let event = try XCTUnwrap(evaluationEvents().first)
        XCTAssertEqual(evaluationEvents().count, 1)
        XCTAssertEqual(event.evaluationCount, 2)
        XCTAssertEqual(event.firstEvaluation, evaluatedAt.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(event.lastEvaluation, later.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(event.timestamp, event.firstEvaluation)
        XCTAssertEqual(event.variant?.key, "variant")
        XCTAssertEqual(event.allocation?.key, "allocation")
        XCTAssertNil(event.error)
    }

    func testEvaluationEventsOfFailedEvaluations() throws {
        let (tracker, aggregator) = makeTrackerAndAggregator()

        tracker.sendFlagEvaluationEvent(evaluation(assignment: nil, errorCode: "FLAG_NOT_FOUND"))
        tracker.sendFlagEvaluationEvent(evaluation(key: "unknown-code", assignment: nil, errorCode: "customer text"))
        tracker.sendFlagEvaluationEvent(evaluation(key: "not-ready", assignment: nil, context: nil, errorCode: "PROVIDER_NOT_READY"))
        aggregator?.sendEvaluations()

        let events = Dictionary(uniqueKeysWithValues: evaluationEvents().map { ($0.flag.key, $0) })
        let notFound = try XCTUnwrap(events["flag"])
        XCTAssertEqual(notFound.error?.message, "FLAG_NOT_FOUND")
        XCTAssertEqual(notFound.runtimeDefaultUsed, true)
        XCTAssertNil(notFound.variant)
        XCTAssertEqual(notFound.firstEvaluation, evaluatedAt.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(try XCTUnwrap(events["unknown-code"]).error?.message, "GENERAL")
        let notReady = try XCTUnwrap(events["not-ready"])
        XCTAssertEqual(notReady.error?.message, "PROVIDER_NOT_READY")
        XCTAssertNil(notReady.targetingKey, "An evaluation without a context has no targeting key")
    }

    func testEvaluationEventsFollowTheConfigurationConsent() throws {
        let (tracker, aggregator) = makeTrackerAndAggregator()
        var assignmentWithConsent = assignment()
        assignmentWithConsent.observeFullEvaluationData = true

        tracker.sendFlagEvaluationEvent(evaluation(key: "protected", assignment: assignmentWithConsent, observeFullEvaluationData: false))
        tracker.sendFlagEvaluationEvent(evaluation(key: "full", observeFullEvaluationData: true))
        tracker.sendFlagEvaluationEvent(evaluation(key: "missing", assignment: nil, observeFullEvaluationData: true, errorCode: "FLAG_NOT_FOUND"))
        aggregator?.sendEvaluations()

        let events = Dictionary(uniqueKeysWithValues: evaluationEvents().map { ($0.flag.key, $0) })
        let protected = try XCTUnwrap(events["protected"])
        XCTAssertEqual(protected.targetingKey, TelemetryTargetingKey(source: "user-1", observeFullEvaluationData: false).value)
        XCTAssertNil(protected.context)
        let full = try XCTUnwrap(events["full"])
        XCTAssertEqual(full.targetingKey, "user-1")
        XCTAssertEqual(full.context?.evaluation, ["plan": .string("pro")])
        XCTAssertEqual(try XCTUnwrap(events["missing"]).targetingKey, "user-1")
    }

    func testEvaluationEventsOmitTheAssignmentToken() throws {
        let (tracker, aggregator) = makeTrackerAndAggregator()
        let context = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["plan": .string("pro"), "dd_assignment_token": .string("token")])

        tracker.sendFlagEvaluationEvent(evaluation(context: context, observeFullEvaluationData: true))
        aggregator?.sendEvaluations()

        XCTAssertEqual(try XCTUnwrap(evaluationEvents().first).context?.evaluation, ["plan": .string("pro")])
    }

    func testWithoutTrackEvaluationsNoEvaluationEventIsSent() {
        let tracker = makeTracker(evaluationAggregator: nil)

        tracker.sendFlagEvaluation(evaluation())

        XCTAssertTrue(evaluationEvents().isEmpty)
        XCTAssertEqual(exposures().count, 1)
    }

    // MARK: - RUM

    func testRUMReceivesTheVariantOfSuccessfulEvaluations() {
        let tracker = makeTracker()

        tracker.sendFlagRUMEvaluation(evaluation())
        tracker.sendFlagRUMEvaluation(evaluation(key: "failed", errorCode: "TYPE_MISMATCH"))
        tracker.sendFlagRUMEvaluation(evaluation(key: "missing", assignment: nil, errorCode: "FLAG_NOT_FOUND"))
        var notAnExperiment = assignment()
        notAnExperiment.doLog = false
        tracker.sendFlagRUMEvaluation(evaluation(key: "rollout", assignment: notAnExperiment))

        XCTAssertEqual(rumEvaluations().map(\.flagKey), ["flag", "rollout"])
        XCTAssertEqual(rumEvaluations().map { $0.value as? String }, ["variant", "variant"])
    }

    func testWithoutTheRUMIntegrationNothingIsSentToRUM() {
        let tracker = makeTracker(rumFlagEvaluationReporter: NOPRUMFlagEvaluationReporter())

        tracker.sendFlagEvaluation(evaluation())

        XCTAssertTrue(rumEvaluations().isEmpty)
    }

    // MARK: - One evaluation

    func testSendFlagEvaluationSendsTheExposureTheEvaluationEventAndTheRUMEvaluation() throws {
        let (tracker, aggregator) = makeTrackerAndAggregator()

        let decision = tracker.sendFlagEvaluation(evaluation())
        aggregator?.sendEvaluations()

        XCTAssertTrue(decision.shouldSend)
        XCTAssertEqual(exposures().count, 1)
        XCTAssertEqual(evaluationEvents().count, 1)
        XCTAssertEqual(rumEvaluations().count, 1)
        XCTAssertFalse(tracker.sendFlagEvaluation(evaluation()).shouldSend)
    }

    // MARK: - Feature

    func testTheFeatureAppliesTheConfigurationSwitches() throws {
        for (trackExposures, trackEvaluations, rumIntegrationEnabled) in [(true, true, true), (false, false, false)] {
            let featureScope = FeatureScopeMock()
            let core = PassthroughCoreMock(dataStore: ExposureCacheDataStoreMock())
            let feature = FlagsFeature(
                configuration: .init(
                    trackExposures: trackExposures,
                    trackEvaluations: trackEvaluations,
                    rumIntegrationEnabled: rumIntegrationEnabled
                ),
                featureScope: featureScope,
                core: core
            )
            XCTAssertTrue(feature.messageReceiver.receive(message: .context(.mockWith(trackingConsent: .granted)), from: core))

            let decision = feature.tracker.sendFlagEvaluation(evaluation())
            feature.flush()

            XCTAssertTrue(decision.shouldSend)
            XCTAssertEqual(featureScope.eventsWritten(ofType: ExposureEvent.self).count, trackExposures ? 1 : 0)
            XCTAssertEqual(core.events(ofType: FlagEvaluationEvent.self).count, trackEvaluations ? 1 : 0)
            XCTAssertEqual(featureScope.messagesSent().compactMap { $0.asPayload as? RUMFlagEvaluationMessage }.count, rumIntegrationEnabled ? 1 : 0)
            let cacheDataStore = try XCTUnwrap(core.dataStore as? ExposureCacheDataStoreMock)
            XCTAssertEqual(cacheDataStore.savedEntries(forKey: PersistentExposureCache.Constants.storageKey)?.count, 1, "Flush saves the cache")
            XCTAssertNil(featureScope.dataStoreMock.value(forKey: PersistentExposureCache.Constants.storageKey), "The cache keeps its own data store")
        }
    }

    func testTheTrackerExistsOnlyAfterFlagsIsEnabled() throws {
        let core = FeatureRegistrationCoreMock()
        XCTAssertNil(Flags.tracker(in: core))

        Flags.enable(in: core)

        let tracker = try XCTUnwrap(Flags.tracker(in: core))
        XCTAssertTrue(tracker === Flags.tracker(in: core))
    }

    func testTheTrackerStartsLoadingTheCache() throws {
        let dataStore = ExposureCacheDataStoreMock()
        let feature = FlagsFeature(
            configuration: .init(trackEvaluations: false),
            featureScope: FeatureScopeMock(),
            core: PassthroughCoreMock(dataStore: dataStore)
        )
        let core = SingleFeatureCoreMock<FlagsFeature>(feature: feature)
        XCTAssertEqual(dataStore.readCount, 0, "Enabling Flags does not read the exposure cache")

        let tracker = try XCTUnwrap(Flags.tracker(in: core))
        XCTAssertEqual(dataStore.readCount, 1)
        let loaded = expectation(description: "loaded")
        tracker.loadExposureCache { loaded.fulfill() }
        wait(for: [loaded], timeout: 5)
        XCTAssertEqual(dataStore.readCount, 1)
    }

    func testClearingAllDataClearsTheExposureCache() throws {
        let core = DatadogCoreProxy(context: .mockWith(trackingConsent: .granted))
        defer { XCTAssertNoThrow(try core.flushAndTearDown()) }
        Flags.enable(with: .init(trackEvaluations: false), in: core)
        core.flush() // Delivers the tracking consent to the exposure cache.
        let tracker = try XCTUnwrap(Flags.tracker(in: core))
        let loaded = expectation(description: "loaded")
        tracker.loadExposureCache { loaded.fulfill() }
        wait(for: [loaded], timeout: 5)
        XCTAssertTrue(tracker.sendFlagExposure(evaluation(key: "before-clear")).shouldSend)
        tracker.flush()
        XCTAssertEqual(savedExposureEntries(in: core)?.count, 1)

        core.clearAllData()

        XCTAssertNil(savedExposureEntries(in: core))
        XCTAssertTrue(tracker.sendFlagExposure(evaluation(key: "after-clear")).shouldSend)
        tracker.flush()
        XCTAssertEqual(savedExposureEntries(in: core), [cacheEntry(key: "after-clear")], "The entries from before the clear are not saved again")
        XCTAssertTrue(tracker.sendFlagExposure(evaluation(key: "before-clear")).shouldSend)
    }

    func testClearingAllDataDropsThePendingEvaluations() throws {
        let core = DatadogCoreProxy(context: .mockWith(trackingConsent: .granted))
        defer { XCTAssertNoThrow(try core.flushAndTearDown()) }
        Flags.enable(with: .init(trackEvaluations: true), in: core)
        let tracker = try XCTUnwrap(Flags.tracker(in: core))
        tracker.sendFlagEvaluationEvent(evaluation(key: "before-clear", observeFullEvaluationData: true))

        core.clearAllData()
        tracker.sendFlagEvaluationEvent(evaluation(key: "after-clear"))
        core.flush()

        let evaluations = core.waitAndReturnEvents(ofFeature: FlagsEvaluationFeature.name, ofType: FlagEvaluationEvent.self)
        XCTAssertEqual(evaluations.map(\.flag.key), ["after-clear"], "The evaluations from before the clear are not written")
    }

    func testTheExposureCacheKeepsTheSavedFlagsOfEveryClient() throws {
        let core = DatadogCoreProxy(context: .mockWith(trackingConsent: .granted))
        defer { XCTAssertNoThrow(try core.flushAndTearDown()) }
        Flags.enable(with: .init(trackEvaluations: false), in: core)
        core.flush() // Delivers the tracking consent to the exposure cache.
        let clientName = PersistentExposureCache.Constants.storageKey
        let flagsDataStore = core.scope(for: FlagsFeature.self).flagsDataStore
        flagsDataStore.setFlagsData(FlagsData(flags: ["flag": assignment()], context: subject, date: .mockAny()), forClientNamed: clientName)
        XCTAssertNotNil(savedFlagsData(in: flagsDataStore, forClientNamed: clientName))

        let tracker = try XCTUnwrap(Flags.tracker(in: core))
        let loaded = expectation(description: "loaded")
        tracker.loadExposureCache { loaded.fulfill() }
        wait(for: [loaded], timeout: 5)
        XCTAssertTrue(tracker.sendFlagExposure(evaluation()).shouldSend)
        tracker.flush()

        XCTAssertEqual(savedExposureEntries(in: core), [cacheEntry(key: "flag")])
        XCTAssertNotNil(savedFlagsData(in: flagsDataStore, forClientNamed: clientName), "The client keeps its saved flags")
    }

    // MARK: - FlagsClient path

    func testTheFlagsClientPathKeepsItsRule() {
        let cacheDataStore = ExposureCacheDataStoreMock()
        let feature = FlagsFeature(
            configuration: .init(trackEvaluations: false),
            featureScope: featureScope,
            core: PassthroughCoreMock(dataStore: cacheDataStore)
        )
        let flagsClientLogger = feature.makeExposureLogger(featureScope)

        XCTAssertTrue(flagsClientLogger.logExposure(for: "flag", assignment: assignment(), evaluationContext: subject).shouldSend)
        let changedAttributes = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["plan": .string("team")])
        XCTAssertFalse(
            flagsClientLogger.logExposure(for: "flag", assignment: assignment(), evaluationContext: changedAttributes).shouldSend,
            "FlagsClient keys exposures by targeting key and flag only"
        )
        feature.flush()

        XCTAssertEqual(exposures().count, 1)
        XCTAssertNil(cacheDataStore.storage[PersistentExposureCache.Constants.storageKey], "FlagsClient exposures stay in memory")
    }

    func testThePathsKeepSeparateCaches() {
        let feature = FlagsFeature(configuration: .init(trackEvaluations: false), featureScope: featureScope, core: FeatureRegistrationCoreMock())
        let flagsClientLogger = feature.makeExposureLogger(featureScope)

        XCTAssertTrue(flagsClientLogger.logExposure(for: "flag", assignment: assignment(), evaluationContext: subject).shouldSend)
        XCTAssertTrue(feature.tracker.sendFlagExposure(evaluation()).shouldSend)
        XCTAssertTrue(feature.tracker.sendFlagExposure(evaluation(key: "other-flag")).shouldSend)
        XCTAssertTrue(flagsClientLogger.logExposure(for: "other-flag", assignment: assignment(), evaluationContext: subject).shouldSend)

        XCTAssertEqual(exposures().count, 4)
    }

    // MARK: - Helpers

    private func makeTracker(
        featureScope: FeatureScopeMock? = nil,
        sendsExposures: Bool = true,
        evaluationAggregator: EvaluationAggregator? = nil,
        rumFlagEvaluationReporter: (any RUMFlagEvaluationReporting)? = nil
    ) -> FlagsTracker {
        let featureScope = featureScope ?? self.featureScope
        return FlagsTracker(
            featureScope: featureScope,
            exposureCache: PersistentExposureCache(featureScope: featureScope, exposureEndpoint: nil, trackingConsent: .granted, saveDelay: 3_600),
            sendsExposures: sendsExposures,
            evaluationAggregator: evaluationAggregator,
            rumFlagEvaluationReporter: rumFlagEvaluationReporter ?? RUMFlagEvaluationReporter(featureScope: featureScope)
        )
    }

    private func makeTrackerAndAggregator() -> (FlagsTracker, EvaluationAggregator?) {
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(now: now), featureScope: evaluationScope, flushInterval: 100)
        return (makeTracker(evaluationAggregator: aggregator), aggregator)
    }

    private func assignment() -> FlagAssignment {
        Self.assignment()
    }

    private static func assignment() -> FlagAssignment {
        FlagAssignment(
            allocationKey: "allocation",
            variationKey: "variant",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true,
            serialID: 3
        )
    }

    private func evaluation(
        key: String = "flag",
        assignment: FlagAssignment? = FlagsTrackerTests.assignment(),
        context: FlagsEvaluationContext? = FlagsTrackerTests.subject,
        configurationID: String? = "configuration-1",
        observeFullEvaluationData: Bool = false,
        errorCode: String? = nil,
        evaluatedAt: Date = FlagsTrackerTests.evaluatedAt
    ) -> FlagsTracker.Evaluation {
        FlagsTracker.Evaluation(
            key: key,
            assignment: assignment,
            context: context,
            configurationID: configurationID,
            observeFullEvaluationData: observeFullEvaluationData,
            errorCode: errorCode,
            evaluatedAt: evaluatedAt
        )
    }

    private func cacheEntry(key: String) -> ExposureCacheEntry {
        ExposureCacheEntry(flagKey: key, subject: subject, assignment: assignment(), configurationID: "configuration-1")
    }

    private func savedExposureEntries(in core: DatadogCoreProxy) -> [ExposureCacheEntry]? {
        let read = expectation(description: "read")
        var entries: [ExposureCacheEntry]?
        // The data store reads only while its scope exists.
        let scope = core.scope(for: FlagsExposureCacheFeature.self)
        scope.dataStore.value(forKey: PersistentExposureCache.Constants.storageKey) { result in
            if case .value(let data, _) = result {
                entries = PersistentExposureCache.decode(data)?.entries
            }
            read.fulfill()
        }
        withExtendedLifetime(scope) {
            wait(for: [read], timeout: 5)
        }
        return entries
    }

    private func savedFlagsData(in flagsDataStore: FlagsDataStore, forClientNamed clientName: String) -> FlagsData? {
        let read = expectation(description: "read")
        var flagsData: FlagsData?
        flagsDataStore.flagsData(forClientNamed: clientName) {
            flagsData = $0
            read.fulfill()
        }
        withExtendedLifetime(flagsDataStore) {
            wait(for: [read], timeout: 5)
        }
        return flagsData
    }

    private func exposures() -> [ExposureEvent] {
        featureScope.eventsWritten(ofType: ExposureEvent.self)
    }

    private func evaluationEvents() -> [FlagEvaluationEvent] {
        evaluationScope.eventsWritten(ofType: FlagEvaluationEvent.self)
    }

    private func rumEvaluations() -> [RUMFlagEvaluationMessage] {
        featureScope.messagesSent().compactMap { $0.asPayload as? RUMFlagEvaluationMessage }
    }
}
