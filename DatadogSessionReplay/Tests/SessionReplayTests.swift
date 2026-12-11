/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import XCTest
import TestUtilities
@testable import DatadogInternal
@_spi(Internal)
@testable import DatadogSessionReplay

class SessionReplayTests: XCTestCase {
    private var core: FeatureRegistrationCoreMock! // swiftlint:disable:this implicitly_unwrapped_optional
    private var config: SessionReplay.Configuration! // swiftlint:disable:this implicitly_unwrapped_optional

    override func setUpWithError() throws {
        core = FeatureRegistrationCoreMock()
        CoreRegistry.register(default: core)
        config = SessionReplay.Configuration(replaySampleRate: 100)
    }

    override func tearDown() {
        core = nil
        config = nil
        CoreRegistry.unregisterDefault()
        XCTAssertEqual(FeatureRegistrationCoreMock.referenceCount, 0)
    }

    // MARK: - Initialization Tests

    func testWhenEnabled_itRegistersSessionReplayFeature() {
        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        XCTAssertNotNil(core.get(feature: SessionReplayFeature.self))
        XCTAssertNotNil(core.get(feature: ResourcesFeature.self))
    }

    // MARK: - Remote Configuration

    func testWhenEnabledWithRemoteSampleRate_itOverridesInCodeSampleRateAtEnableTime() {
        // Given — in-code sample rate is 0 (would not record), remote enables it
        config = SessionReplay.Configuration(replaySampleRate: 0)
        core.remoteConfiguration = .mockWith(sessionReplay: .mockWith(sampleRate: 100))

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        XCTAssertNotNil(
            core.get(feature: SessionReplayFeature.self),
            "Remote `sampleRate` must override the in-code value at enable time, enabling recording"
        )
    }

    func testWhenEnabledWithRemoteSampleRateZero_itDisablesRecordingAtEnableTime() {
        // Given — in-code sample rate records, remote disables it
        config = SessionReplay.Configuration(replaySampleRate: 100)
        core.remoteConfiguration = .mockWith(sessionReplay: .mockWith(sampleRate: 0))

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        XCTAssertNil(
            core.get(feature: SessionReplayFeature.self),
            "Remote `sampleRate` of 0 must override the in-code value at enable time, disabling recording"
        )
    }

    func testWhenEnabledWithRemoteConfiguration_itInjectsConfigurationAtEnableTime() throws {
        // Given in-code values that all differ from the remote ones
        config = SessionReplay.Configuration(
            replaySampleRate: 10,
            textAndInputPrivacyLevel: .maskSensitiveInputs,
            imagePrivacyLevel: .maskNone,
            touchPrivacyLevel: .show
        )
        core.remoteConfiguration = .mockWith(sessionReplay: .mockWith(
            imagePrivacy: .maskAll,
            sampleRate: 90,
            textAndInputPrivacy: .maskAllInputs,
            touchPrivacy: .hide
        ))

        // When
        SessionReplay.enable(with: config, in: core)

        // Then the merged remote values are injected into the recording coordinator at enable time
        let sr = try XCTUnwrap(core.get(feature: SessionReplayFeature.self))
        XCTAssertEqual(sr.recordingCoordinator.replaySampleRate, 90)
        XCTAssertEqual(sr.recordingCoordinator.textAndInputPrivacy, .maskAllInputs)
        XCTAssertEqual(sr.recordingCoordinator.imagePrivacy, .maskAll)
        XCTAssertEqual(sr.recordingCoordinator.touchPrivacy, .hide)
    }

    func testWhenEnabledWithNoRemoteConfiguration_itUsesInCodeConfiguration() {
        // Given
        config = SessionReplay.Configuration(replaySampleRate: 100)
        core.remoteConfiguration = nil

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        XCTAssertNotNil(
            core.get(feature: SessionReplayFeature.self),
            "Without remote configuration, Session Replay must behave exactly as configured in-code"
        )
    }

    func testWhenEnabledInNOPCore_itPrintsError() {
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }

        // When
        SessionReplay.enable(with: config, in: NOPDatadogCore())

        // Then
        XCTAssertEqual(
            printFunction.printedMessage,
            "🔥 Datadog SDK usage error: Datadog SDK must be initialized before calling `SessionReplay.enable(with:)`."
        )
    }

    func testWhenEnabledMultipleTimes_itPrintsError() {
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }

        // When
        SessionReplay.enable(with: config, in: core)
        SessionReplay.enable(with: config, in: core)

        // Then
        XCTAssertEqual(
            printFunction.printedMessage,
            "🔥 Datadog SDK usage error: Session Replay is already enabled and does not support multiple instances. The existing instance will continue to be used."
        )
    }

    // MARK: - Configuration Tests

    func testWhenEnabledWithDefaultConfiguration() throws {
        config = SessionReplay.Configuration(replaySampleRate: 42)

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let sr = try XCTUnwrap(core.get(feature: SessionReplayFeature.self))
        XCTAssertEqual(sr.recordingCoordinator.replaySampleRate, 42)
        XCTAssertEqual(sr.recordingCoordinator.textAndInputPrivacy, .maskAll)
        XCTAssertEqual(sr.recordingCoordinator.imagePrivacy, .maskAll)
        XCTAssertEqual(sr.recordingCoordinator.touchPrivacy, .hide)
        XCTAssertNil((sr.requestBuilder as? SegmentRequestBuilder)?.customUploadURL)
        let r = try XCTUnwrap(core.get(feature: ResourcesFeature.self))
        XCTAssertNil((r.requestBuilder as? ResourceRequestBuilder)?.customUploadURL)
    }

    func testWhenEnabledWithNewAPI() throws {
        let textAndInputPrivacy: TextAndInputPrivacyLevel = .mockRandom()
        let imagePrivacy: ImagePrivacyLevel = .mockRandom()
        let touchPrivacy: TouchPrivacyLevel = .mockRandom()
        config = SessionReplay.Configuration(
            replaySampleRate: 42,
            textAndInputPrivacyLevel: textAndInputPrivacy,
            imagePrivacyLevel: imagePrivacy,
            touchPrivacyLevel: touchPrivacy
        )

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let sr = try XCTUnwrap(core.get(feature: SessionReplayFeature.self))
        XCTAssertEqual(sr.recordingCoordinator.replaySampleRate, 42)
        XCTAssertEqual(sr.recordingCoordinator.textAndInputPrivacy, textAndInputPrivacy)
        XCTAssertEqual(sr.recordingCoordinator.imagePrivacy, imagePrivacy)
        XCTAssertEqual(sr.recordingCoordinator.touchPrivacy, touchPrivacy)
        XCTAssertNil((sr.requestBuilder as? SegmentRequestBuilder)?.customUploadURL)
        let r = try XCTUnwrap(core.get(feature: ResourcesFeature.self))
        XCTAssertNil((r.requestBuilder as? ResourceRequestBuilder)?.customUploadURL)
    }

    func testWhenEnabledWithReplaySampleRate() throws {
        let random: Float = .mockRandom(min: 0, max: 100)
        config.replaySampleRate = random

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let sr = try XCTUnwrap(core.get(feature: SessionReplayFeature.self))
        XCTAssertEqual(sr.recordingCoordinator.replaySampleRate, random)
    }

    func testWhenEnabled_itUpdateCoreContext() throws {
        let core = PassthroughCoreMock()
        let random: SampleRate = .mockRandom(min: 0, max: 100)
        let startRecordingImmediately: Bool = .mockRandom()
        config.replaySampleRate = random
        config.startRecordingImmediately = startRecordingImmediately

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let config = try XCTUnwrap(core.context.additionalContext(ofType: SessionReplayCoreContext.Configuration.self))
        XCTAssertEqual(config.sampleRate, random)
        XCTAssertEqual(config.startRecordingManually, !startRecordingImmediately)
    }

    func testWhenEnabled_itUpdatesCoreContextWithEnabledFeatureFlags() throws {
        let core = PassthroughCoreMock()
        config.featureFlags[.swiftui] = true
        config.featureFlags[.heatmaps] = true
        config.featureFlags[.compositionTreeRecording] = true

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let config = try XCTUnwrap(core.context.additionalContext(ofType: SessionReplayCoreContext.Configuration.self))
        XCTAssertEqual(config.experimentalFeatures, ["composition_tree_recording", "heatmaps", "swiftui"])
    }

    func testWhenEnabledWithCustomEndpoint() throws {
        let random: URL = .mockRandom()
        config.customEndpoint = random

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let sr = try XCTUnwrap(core.get(feature: SessionReplayFeature.self))
        XCTAssertEqual((sr.requestBuilder as? SegmentRequestBuilder)?.customUploadURL, random)
    }

    func testWhenEnabledWithDebugSDKArgument() throws {
        // Given
        config.replaySampleRate = .mockRandom(min: 0, max: 100)
        config.debugSDK = true

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let sr = try XCTUnwrap(core.get(feature: SessionReplayFeature.self))
        XCTAssertEqual(sr.recordingCoordinator.replaySampleRate, 100)
    }

    func testWhenEnabledWithNoDebugSDKArgument() throws {
        // Given
        let random: Float = .mockRandom(min: 0, max: 100)
        config.replaySampleRate = random
        config.debugSDK = false

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let sr = try XCTUnwrap(core.get(feature: SessionReplayFeature.self))
        XCTAssertEqual(sr.recordingCoordinator.replaySampleRate, random)
    }

    func testWhenEnabledWithCompositionTreeRecordingFeatureFlag_itUsesLayerTreeRecordingCoordinator() throws {
        // Given
        config.featureFlags[.compositionTreeRecording] = true

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        let sessionReplay = try XCTUnwrap(core.get(feature: SessionReplayFeature.self))
        XCTAssertTrue(sessionReplay.recordingCoordinator is LayerTreeRecordingCoordinator)
        XCTAssertNotNil(core.get(feature: ResourcesFeature.self))
    }

    func testItDoesntStartFeatureWhenSamplingRateIsZero() throws {
        // Given
        config.replaySampleRate = 0

        // When
        SessionReplay.enable(with: config, in: core)

        // Then
        XCTAssertNil(core.get(feature: SessionReplayFeature.self))
        XCTAssertNil(core.get(feature: ResourcesFeature.self))
    }

    // MARK: Telemetry

    func testWhenEnabled_itSendsConfigurationTelemetry() throws {
        // Given
        let sampleRate: Int64 = .mockRandom(min: 1, max: 100) // 0 disables the feature, so no telemetry is sent
        let startRecordingImmediately: Bool = .mockRandom()
        let textAndInputPrivacyLevel: TextAndInputPrivacyLevel = .mockRandom()
        let imagePrivacyLevel: ImagePrivacyLevel = .mockRandom()
        let touchPrivacyLevel: TouchPrivacyLevel = .mockRandom()
        let messageReceiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: messageReceiver)

        // When
        SessionReplay.enable(
            with: SessionReplay.Configuration(
                replaySampleRate: Float(sampleRate),
                textAndInputPrivacyLevel: textAndInputPrivacyLevel,
                imagePrivacyLevel: imagePrivacyLevel,
                touchPrivacyLevel: touchPrivacyLevel,
                startRecordingImmediately: startRecordingImmediately,
                featureFlags: [.swiftui: true]
            ),
            in: core
        )

        // Then
        let configuration = try XCTUnwrap(messageReceiver.messages.firstTelemetry?.asConfiguration)
        XCTAssertEqual(configuration.sessionReplaySampleRate, sampleRate)
        XCTAssertEqual(
            configuration.experimentalFeatures,
            ["sr.composition_tree_recording:false", "sr.heatmaps:false", "sr.screenChangeScheduling:false", "sr.swiftui:true"]
        )
        XCTAssertNil(configuration.defaultPrivacyLevel)
        XCTAssertEqual(configuration.textAndInputPrivacyLevel, textAndInputPrivacyLevel.rawValue)
        XCTAssertEqual(configuration.imagePrivacyLevel, imagePrivacyLevel.rawValue)
        XCTAssertEqual(configuration.touchPrivacyLevel, touchPrivacyLevel.rawValue)
        XCTAssertEqual(configuration.startRecordingImmediately, startRecordingImmediately)
    }

    func testWhenEnabled_itSendsConfigurationTelemetry_withNewApi() throws {
        // Given
        let sampleRate: Int64 = .mockRandom(min: 1, max: 100) // 0 disables the feature, so no telemetry is sent
        let textAndInputLevel: TextAndInputPrivacyLevel = .mockRandom()
        let imageLevel: ImagePrivacyLevel = .mockRandom()
        let touchLevel: TouchPrivacyLevel = .mockRandom()
        let startRecordingImmediately: Bool = .mockRandom()
        let messageReceiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: messageReceiver)

        // When
        SessionReplay.enable(
            with: SessionReplay.Configuration(
                replaySampleRate: Float(sampleRate),
                textAndInputPrivacyLevel: textAndInputLevel,
                imagePrivacyLevel: imageLevel,
                touchPrivacyLevel: touchLevel,
                startRecordingImmediately: startRecordingImmediately
            ),
            in: core
        )

        // Then
        let configuration = try XCTUnwrap(messageReceiver.messages.firstTelemetry?.asConfiguration)
        XCTAssertEqual(configuration.sessionReplaySampleRate, sampleRate)
        XCTAssertNil(configuration.defaultPrivacyLevel)
        XCTAssertEqual(configuration.textAndInputPrivacyLevel, textAndInputLevel.rawValue)
        XCTAssertEqual(configuration.imagePrivacyLevel, imageLevel.rawValue)
        XCTAssertEqual(configuration.touchPrivacyLevel, touchLevel.rawValue)
        XCTAssertEqual(configuration.startRecordingImmediately, startRecordingImmediately)
    }

    // MARK: - Recording Tests

    func testWhenStartInNOPCore_itPrintsError() {
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }

        // When
        SessionReplay.startRecording(in: NOPDatadogCore())

        // Then
        XCTAssertEqual(
            printFunction.printedMessage,
            "🔥 Datadog SDK usage error: Session Replay must be initialized before calling `SessionReplay.startRecording()`."
        )
    }
}
#endif
