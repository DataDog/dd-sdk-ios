/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogRUM

/// Utility to access the convenience methods defined in `Telemetry` protocol extension while sending telemetry to tested receiver.
private struct TelemetryMock: Telemetry {
    let receiver: TelemetryReceiver

    init(with receiver: TelemetryReceiver) {
        self.receiver = receiver
    }

    func send(telemetry: TelemetryMessage) {
        let result = receiver.receive(message: .telemetry(telemetry), from: NOPDatadogCore())
        XCTAssertTrue(result, "It must accept every message")
    }
}

class TelemetryReceiverTests: XCTestCase {
    private let featureScope = FeatureScopeMock()

    // MARK: - Sending Telemetry events

    func testSendTelemetryDebug() {
        featureScope.contextMock = .mockWith(
            version: "app-version",
            source: "flutter",
            sdkVersion: "sdk-version"
        )

        // Given
        let applicationID: String = .mockRandom()
        let receiver = TelemetryReceiver.mockWith(
            featureScope: featureScope,
            applicationID: applicationID,
            dateProvider: RelativeDateProvider(
                using: .init(timeIntervalSince1970: 0)
            )
        )

        // When: no RUM context exists, e.g. the session expired or was stopped
        TelemetryMock(with: receiver).debug("Hello world!", attributes: ["foo": 42])

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first
        XCTAssertEqual(event?.date, 0)
        XCTAssertEqual(event?.version, "sdk-version")
        XCTAssertEqual(event?.service, "dd-sdk-ios")
        XCTAssertEqual(event?.source, .flutter)
        XCTAssertEqual(event?.telemetry.message, "Hello world!")
        XCTAssertEqual(event?.telemetry.telemetryInfo["foo"] as? Int, 42)
        XCTAssertEqual(event?.effectiveSampleRate, 100)
        XCTAssertEqual(event?.application?.id, applicationID, "It should attribute the event to the RUM application even with no session")
    }

    func testSendTelemetryError() {
        featureScope.contextMock = .mockWith(
            version: "app-version",
            source: "ios",
            sdkVersion: "sdk-version"
        )

        // Given
        let applicationID: String = .mockRandom()
        let receiver = TelemetryReceiver.mockWith(
            featureScope: featureScope,
            applicationID: applicationID,
            dateProvider: RelativeDateProvider(
                using: .init(timeIntervalSince1970: 0)
            )
        )

        // When: no RUM context exists, e.g. the session expired or was stopped
        #sourceLocation(file: "File.swift", line: 1)
        TelemetryMock(with: receiver).error("Oops", kind: "OutOfMemory", stack: "a\nhay\nneedle\nstack")
        #sourceLocation()

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryErrorEvent.self).first
        XCTAssertEqual(event?.date, 0)
        XCTAssertEqual(event?.version, "sdk-version")
        XCTAssertEqual(event?.service, "dd-sdk-ios")
        XCTAssertEqual(event?.source, .ios)
        XCTAssertEqual(event?.telemetry.message, "Oops")
        XCTAssertEqual(event?.telemetry.error?.kind, "OutOfMemory")
        XCTAssertEqual(event?.telemetry.error?.stack, "\(moduleName())/File.swift:1\na\nhay\nneedle\nstack")
        XCTAssertEqual(event?.effectiveSampleRate, 100)
        XCTAssertEqual(event?.application?.id, applicationID, "It should attribute the event to the RUM application even with no session")
    }

    func testSendTelemetryDebug_withRUMContext() {
        // Given
        let rumContext: RUMCoreContext = .mockRandom()
        featureScope.contextMock.set(additionalContext: rumContext)
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, applicationID: rumContext.applicationID)

        // When
        TelemetryMock(with: receiver).debug("telemetry debug", attributes: ["foo": 42])

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first
        XCTAssertEqual(event?.telemetry.message, "telemetry debug")
        XCTAssertEqual(event?.application?.id, rumContext.applicationID)
        XCTAssertEqual(event?.session?.id, rumContext.sessionID)
        XCTAssertEqual(event?.view?.id, rumContext.viewID)
        XCTAssertEqual(event?.action?.id.stringValue, rumContext.userActionID)
        XCTAssertEqual(event?.telemetry.telemetryInfo["foo"] as? Int, 42)
        XCTAssertEqual(event?.effectiveSampleRate, 100)
    }

    func testSendTelemetryError_withRUMContext() throws {
        // Given
        let rumContext: RUMCoreContext = .mockRandom()
        featureScope.contextMock.set(additionalContext: rumContext)
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, applicationID: rumContext.applicationID)

        // When
        TelemetryMock(with: receiver).error("telemetry error")

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryErrorEvent.self).first
        XCTAssertEqual(event?.telemetry.message, "telemetry error")
        XCTAssertEqual(event?.application?.id, rumContext.applicationID)
        XCTAssertEqual(event?.session?.id, rumContext.sessionID)
        XCTAssertEqual(event?.view?.id, rumContext.viewID)
        XCTAssertEqual(event?.action?.id.stringValue, rumContext.userActionID)
        XCTAssertEqual(event?.effectiveSampleRate, 100)
    }

    func testAddingUptimeAttribute() throws {
        let processLaunchDate = Date()
        let dateProvider = DateProviderMock(now: processLaunchDate + 1.42)
        featureScope.contextMock = .mockWith(launchInfo: .mockWith(processLaunchDate: processLaunchDate))

        // Given
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, dateProvider: dateProvider)

        // When
        let telemetry = TelemetryMock(with: receiver)
        telemetry.debug("Debug", attributes: ["foo": 1])
        telemetry.error("Error")
        telemetry.metric(name: "Metric", attributes: ["bar": 2], sampleRate: 100)

        // Then
        let debugEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first)
        let errorEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: TelemetryErrorEvent.self).first)
        let metricEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).last)
        XCTAssertEqual(debugEvent.telemetry.message, "Debug")
        XCTAssertEqual(debugEvent.telemetry.telemetryInfo[TelemetryReceiver.uptimeAttributeName] as? Int64, 1_420)
        XCTAssertEqual(debugEvent.telemetry.telemetryInfo["foo"] as? Int, 1)

        XCTAssertEqual(errorEvent.telemetry.message, "Error")
        XCTAssertEqual(errorEvent.telemetry.telemetryInfo[TelemetryReceiver.uptimeAttributeName] as? Int64, 1_420)

        XCTAssertEqual(metricEvent.telemetry.message, "[Mobile Metric] Metric")
        XCTAssertEqual(metricEvent.telemetry.telemetryInfo[TelemetryReceiver.uptimeAttributeName] as? Int64, 1_420)
        XCTAssertEqual(metricEvent.telemetry.telemetryInfo["bar"] as? Int, 2)
    }

    // MARK: - Filtering & Limiting

    func testSendTelemetry_discardDuplicates() throws {
        // Given
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope)
        let telemetry = TelemetryMock(with: receiver)

        // When
        telemetry.debug(id: "0", message: "telemetry debug 0")
        telemetry.error(id: "0", message: "telemetry debug 1", kind: "error.kind", stack: "error.stack")
        telemetry.debug(id: "0", message: "telemetry debug 2")
        telemetry.debug(id: "1", message: "telemetry debug 3")

        for _ in 0...10 {
            // telemetry id is composed of the file, line number, and message
            telemetry.debug("telemetry debug 4")
        }

        for index in 5...10 {
            // telemetry id is composed of the file, line number, and message
            telemetry.debug("telemetry debug \(index)")
        }

        telemetry.debug("telemetry debug 11")

        // Then
        let events = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self)
        XCTAssertEqual(events.count, 10)
        XCTAssertTrue(featureScope.eventsWritten(ofType: TelemetryErrorEvent.self).isEmpty)
        XCTAssertEqual(events[0].telemetry.message, "telemetry debug 0")
        XCTAssertEqual(events[1].telemetry.message, "telemetry debug 3")
        XCTAssertEqual(events[2].telemetry.message, "telemetry debug 4")
        XCTAssertEqual(events[3].telemetry.message, "telemetry debug 5")
        XCTAssertEqual(events.last?.telemetry.message, "telemetry debug 11")
    }

    func testSendTelemetry_toSessionLimit() throws {
        // Given
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, sampler: .mockKeepAll())
        let telemetry = TelemetryMock(with: receiver)

        // When
        // sends 101 telemetry events
        for index in 0..<(TelemetryReceiver.maxEventsPerSessions * 2) {
            // swiftlint:disable opening_brace
            oneOf([
                { telemetry.debug(id: "\(index)", message: .mockAny()) },
                { telemetry.error(id: "\(index)", message: .mockAny(), kind: .mockAny(), stack: .mockAny()) },
                { telemetry.metric(name: .mockAny(), attributes: [:]) }
            ])
            // swiftlint:enable opening_brace
        }

        // Then
        let debugEvents = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self)
        let errorEvents = featureScope.eventsWritten(ofType: TelemetryErrorEvent.self)
        XCTAssertEqual(debugEvents.count + errorEvents.count, 100)
    }

    // MARK: - Sampling

    func testSampledTelemetry_rejectAll() throws {
        // Given
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, sampler: .mockRejectAll())
        let telemetry = TelemetryMock(with: receiver)

        // When
        // sends 10 telemetry events
        for index in 0..<10 {
            // swiftlint:disable opening_brace
            oneOf([
                { telemetry.debug(id: "debug-\(index)", message: .mockAny()) },
                { telemetry.error(id: "error-\(index)", message: .mockAny(), kind: .mockAny(), stack: .mockAny()) },
                { telemetry.configuration(batchSize: .mockAny()) },
                { telemetry.metric(name: .mockAny(), attributes: [:]) }
            ])
            // swiftlint:enable opening_brace
        }

        // Then
        let events = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self)
        XCTAssertEqual(events.count, 0)
    }

    func testSampledTelemetry_rejectAllConfiguration() throws {
        // Given
        let receiver = TelemetryReceiver.mockWith(
            featureScope: featureScope,
            sampler: .mockKeepAll(),
            configurationExtraSampler: .mockRejectAll()
        )
        let telemetry = TelemetryMock(with: receiver)

        // When
        for index in 0..<10 {
            telemetry.debug(id: "debug-\(index)", message: .mockAny())
            telemetry.error(id: "error-\(index)", message: .mockAny(), kind: .mockAny(), stack: .mockAny())
            telemetry.metric(name: .mockAny(), attributes: [:], sampleRate: 100)
            telemetry.configuration(batchSize: .mockAny())
        }

        // Then
        XCTAssertEqual(featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).count, 20, "It should keep 10 debug events and 10 metrics")
        XCTAssertEqual(featureScope.eventsWritten(ofType: TelemetryErrorEvent.self).count, 10, "It should keep 10 error events")
        XCTAssertTrue(featureScope.eventsWritten(ofType: TelemetryConfigurationEvent.self).isEmpty, "It should reject all configuration events")
    }

    func testSampledTelemetry_rejectAllMetrics() throws {
        // Given
        let receiver = TelemetryReceiver.mockWith(
            featureScope: featureScope,
            sampler: .mockKeepAll()
        )
        let telemetry = TelemetryMock(with: receiver)

        // When
        for index in 0..<10 {
            telemetry.debug(id: "debug-\(index)", message: .mockAny())
            telemetry.error(id: "error-\(index)", message: .mockAny(), kind: .mockAny(), stack: .mockAny())
            telemetry.metric(name: .mockAny(), attributes: [:], sampleRate: 0)
            telemetry.configuration(batchSize: .mockAny())
        }

        // Then
        XCTAssertEqual(featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).count, 10, "It should keep 10 debug events but no metrics")
        XCTAssertEqual(featureScope.eventsWritten(ofType: TelemetryErrorEvent.self).count, 10, "It should keep 10 error events")
        XCTAssertEqual(featureScope.eventsWritten(ofType: TelemetryConfigurationEvent.self).count, 1, "It should keep 1 configuration event")
    }

    func testSendTelemetry_resetAfterSessionExpire() throws {
        // Given
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope)
        let telemetry = TelemetryMock(with: receiver)
        let applicationId: String = .mockRandom()

        featureScope.contextMock.set(
            additionalContext: RUMCoreContext.mockWith(
                applicationID: applicationId,
                sessionID: .mockRandom()
            )
        )
        telemetry.debug(id: "0", message: "telemetry debug")

        // When
        featureScope.contextMock.set(
            additionalContext: RUMCoreContext.mockWith(
                applicationID: applicationId,
                sessionID: .mockRandom()
            )
        )
        telemetry.debug(id: "0", message: "telemetry debug")

        // Then
        let events = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self)
        XCTAssertEqual(events.count, 2, "It should record two telemetries of the same ID as they belong to different session ID")
    }

    // MARK: - Configuration Telemetry Events

    func testSendTelemetryConfiguration() {
        featureScope.contextMock = .mockWith(
            version: "app-version",
            source: "unity",
            sdkVersion: "sdk-version"
        )

        // Given
        let applicationID: String = .mockRandom()
        let receiver = TelemetryReceiver.mockWith(
            featureScope: featureScope,
            applicationID: applicationID,
            dateProvider: RelativeDateProvider(using: .init(timeIntervalSince1970: 0))
        )
        let telemetry = TelemetryMock(with: receiver)

        let backgroundTasksEnabled: Bool? = .mockRandom()
        let batchProcessingLevel: Int64? = .mockRandom()
        let batchSize: Int64? = .mockRandom()
        let batchUploadFrequency: Int64? = .mockRandom()
        let dartVersion: String? = .mockRandom()
        let experimentalFeatures: [String]? = ["rum.viewUpdates:true", "sr.swiftui:false"]
        let mobileVitalsUpdatePeriod: Int64? = .mockRandom()
        let sessionSampleRate: Int64? = .mockRandom()
        let telemetrySampleRate: Int64? = .mockRandom()
        let traceSampleRate: Int64? = .mockRandom()
        let swiftUIViewTrackingEnabled: Bool? = .mockRandom()
        let swiftUIActionTrackingEnabled: Bool? = .mockRandom()
        let trackBackgroundEvents: Bool? = .mockRandom()
        let trackCrossPlatformLongTasks: Bool? = .mockRandom()
        let trackErrors: Bool? = .mockRandom()
        let trackFlutterPerformance: Bool? = .mockRandom()
        let trackFrustrations: Bool? = .mockRandom()
        let trackUserInteractions: Bool? = .mockRandom()
        let trackLongTask: Bool? = .mockRandom()
        let trackNativeLongTasks: Bool? = .mockRandom()
        let trackNativeViews: Bool? = .mockRandom()
        let trackNetworkRequests: Bool? = .mockRandom()
        let trackViewsManually: Bool? = .mockRandom()
        let unityVersion: String? = .mockRandom()
        let mauiVersion: String? = .mockRandom()
        let unrealVersion: String? = .mockRandom()
        let useClientSideStats: Bool? = .mockRandom()
        let useDisallowList: Bool? = .mockRandom()
        let useFirstPartyHosts: Bool? = .mockRandom()
        let useLocalEncryption: Bool? = .mockRandom()
        let useProxy: Bool? = .mockRandom()
        let useTracing: Bool? = .mockRandom()

        // When
        telemetry.configuration(
            backgroundTasksEnabled: backgroundTasksEnabled,
            batchProcessingLevel: batchProcessingLevel,
            batchSize: batchSize,
            batchUploadFrequency: batchUploadFrequency,
            dartVersion: dartVersion,
            experimentalFeatures: experimentalFeatures,
            mobileVitalsUpdatePeriod: mobileVitalsUpdatePeriod,
            sessionSampleRate: sessionSampleRate,
            telemetrySampleRate: telemetrySampleRate,
            traceSampleRate: traceSampleRate,
            swiftUIViewTrackingEnabled: swiftUIViewTrackingEnabled,
            swiftUIActionTrackingEnabled: swiftUIActionTrackingEnabled,
            trackBackgroundEvents: trackBackgroundEvents,
            trackCrossPlatformLongTasks: trackCrossPlatformLongTasks,
            trackErrors: trackErrors,
            trackFlutterPerformance: trackFlutterPerformance,
            trackFrustrations: trackFrustrations,
            trackLongTask: trackLongTask,
            trackNativeLongTasks: trackNativeLongTasks,
            trackNativeViews: trackNativeViews,
            trackNetworkRequests: trackNetworkRequests,
            trackUserInteractions: trackUserInteractions,
            trackViewsManually: trackViewsManually,
            unityVersion: unityVersion,
            mauiVersion: mauiVersion,
            unrealVersion: unrealVersion,
            useClientSideStats: useClientSideStats,
            useDisallowList: useDisallowList,
            useFirstPartyHosts: useFirstPartyHosts,
            useLocalEncryption: useLocalEncryption,
            useProxy: useProxy,
            useTracing: useTracing
        )

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryConfigurationEvent.self).first
        XCTAssertEqual(event?.date, 0)
        XCTAssertEqual(event?.version, "sdk-version")
        XCTAssertEqual(event?.service, "dd-sdk-ios")
        XCTAssertEqual(event?.source, .unity)
        XCTAssertEqual(event?.telemetry.configuration.backgroundTasksEnabled, backgroundTasksEnabled)
        XCTAssertEqual(event?.telemetry.configuration.batchProcessingLevel, batchProcessingLevel)
        XCTAssertEqual(event?.telemetry.configuration.batchSize, batchSize)
        XCTAssertEqual(event?.telemetry.configuration.batchUploadFrequency, batchUploadFrequency)
        XCTAssertEqual(event?.telemetry.configuration.dartVersion, dartVersion)
        XCTAssertEqual(event?.experimentalFeatures, experimentalFeatures)
        XCTAssertEqual(event?.telemetry.configuration.mobileVitalsUpdatePeriod, mobileVitalsUpdatePeriod)
        XCTAssertNil(event?.telemetry.configuration.profilingApplicationLaunchSampleRate)
        XCTAssertNil(event?.telemetry.configuration.profilingSampleRate)
        XCTAssertEqual(event?.telemetry.configuration.sessionSampleRate, sessionSampleRate)
        XCTAssertEqual(event?.telemetry.configuration.telemetrySampleRate, telemetrySampleRate)
        XCTAssertEqual(event?.telemetry.configuration.swiftuiViewTrackingEnabled, swiftUIViewTrackingEnabled)
        XCTAssertEqual(event?.telemetry.configuration.swiftuiActionTrackingEnabled, swiftUIActionTrackingEnabled)
        XCTAssertEqual(event?.telemetry.configuration.traceSampleRate, traceSampleRate)
        XCTAssertEqual(event?.telemetry.configuration.trackBackgroundEvents, trackBackgroundEvents)
        XCTAssertEqual(event?.telemetry.configuration.trackCrossPlatformLongTasks, trackCrossPlatformLongTasks)
        XCTAssertEqual(event?.telemetry.configuration.trackErrors, trackErrors)
        XCTAssertEqual(event?.telemetry.configuration.trackFlutterPerformance, trackFlutterPerformance)
        XCTAssertEqual(event?.telemetry.configuration.trackFrustrations, trackFrustrations)
        XCTAssertEqual(event?.telemetry.configuration.trackInteractions, trackUserInteractions)
        XCTAssertEqual(event?.telemetry.configuration.trackUserInteractions, trackUserInteractions)
        XCTAssertEqual(event?.telemetry.configuration.trackLongTask, trackLongTask)
        XCTAssertEqual(event?.telemetry.configuration.trackNativeLongTasks, trackNativeLongTasks)
        XCTAssertEqual(event?.telemetry.configuration.trackNativeViews, trackNativeViews)
        XCTAssertEqual(event?.telemetry.configuration.trackNetworkRequests, trackNetworkRequests)
        XCTAssertEqual(event?.telemetry.configuration.trackViewsManually, trackViewsManually)
        XCTAssertEqual(event?.telemetry.configuration.unityVersion, unityVersion)
        XCTAssertEqual(event?.telemetry.configuration.mauiVersion, mauiVersion)
        XCTAssertEqual(event?.telemetry.configuration.unrealVersion, unrealVersion)
        XCTAssertEqual(event?.telemetry.configuration.useClientSideStats, useClientSideStats)
        XCTAssertEqual(event?.telemetry.configuration.useDisallowList, useDisallowList)
        XCTAssertEqual(event?.telemetry.configuration.useFirstPartyHosts, useFirstPartyHosts)
        XCTAssertEqual(event?.telemetry.configuration.useLocalEncryption, useLocalEncryption)
        XCTAssertEqual(event?.telemetry.configuration.useProxy, useProxy)
        XCTAssertEqual(event?.telemetry.configuration.useTracing, useTracing)
        XCTAssertEqual(event?.effectiveSampleRate, 100)
        XCTAssertEqual(event?.application?.id, applicationID, "It should attribute the event to the RUM application even with no session")
    }

    func testSendTelemetryConfiguration_serializesProfilingSampleRates() throws {
        // Given
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope)
        let telemetry = TelemetryMock(with: receiver)

        // When
        telemetry.configuration(profilingApplicationLaunchSampleRate: 12.5, profilingSampleRate: 37.5)

        // Then
        let event = try XCTUnwrap(featureScope.eventsWritten(ofType: TelemetryConfigurationEvent.self).first)
        let data = try JSONEncoder().encode(event)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let telemetryJSON = try XCTUnwrap(json["telemetry"] as? [String: Any])
        let configurationJSON = try XCTUnwrap(telemetryJSON["configuration"] as? [String: Any])
        XCTAssertEqual(configurationJSON["profiling_application_launch_sample_rate"] as? Double, 12.5)
        XCTAssertEqual(configurationJSON["profiling_sample_rate"] as? Double, 37.5)
        XCTAssertNil(configurationJSON["profiling_anr_enabled"])
    }

    // MARK: - Track Resource Headers Configuration Telemetry

    func testSendTelemetryConfiguration_trackResourceHeaders() {
        // Given
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope)
        let telemetry = TelemetryMock(with: receiver)
        let trackResourceHeaders: TelemetryConfigurationEvent.Telemetry.Configuration.TrackResourceHeaders = [.defaultHeaders, .custom].randomElement()!

        // When
        telemetry.configuration(trackResourceHeaders: trackResourceHeaders.rawValue)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryConfigurationEvent.self).first
        XCTAssertEqual(event?.telemetry.configuration.trackResourceHeaders, trackResourceHeaders)
    }

    // MARK: - Metrics Telemetry Events

    func testSendTelemetryMetric() throws {
        let deviceMock: DeviceInfo = .mockRandom()
        let osMock: OperatingSystem = .mockRandom()
        featureScope.contextMock = .mockWith(
            version: "app-version",
            source: "react-native",
            sdkVersion: "sdk-version",
            device: deviceMock,
            os: osMock
        )

        // Given
        let receiver = TelemetryReceiver.mockWith(
            featureScope: featureScope,
            dateProvider: RelativeDateProvider(using: .init(timeIntervalSince1970: 0))
        )

        // When
        let randomName: String = .mockRandom()
        let randomAttributes = mockRandomAttributes()
        TelemetryMock(with: receiver).metric(name: randomName, attributes: randomAttributes, sampleRate: 100)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first
        XCTAssertEqual(event?.date, 0)
        XCTAssertEqual(event?.version, "sdk-version")
        XCTAssertEqual(event?.service, "dd-sdk-ios")
        XCTAssertEqual(event?.source, .reactNative)
        XCTAssertEqual(event?.telemetry.message, "[Mobile Metric] \(randomName)")
        XCTAssertEqual(event?.effectiveSampleRate, 100)
        randomAttributes.forEach { key, value in
            DDAssertReflectionEqual(event?.telemetry.telemetryInfo[key], value)
        }
        let device = try XCTUnwrap(event?.telemetry.device)
        XCTAssertEqual(device.model, deviceMock.model)
        XCTAssertEqual(device.brand, deviceMock.brand)
        XCTAssertEqual(device.architecture, deviceMock.architecture)
        XCTAssertEqual(device.logicalCpuCount, deviceMock.logicalCpuCount)
        XCTAssertEqual(device.totalRam, deviceMock.totalRam)
        let os = try XCTUnwrap(event?.telemetry.os)
        XCTAssertEqual(os.version, osMock.version)
        XCTAssertEqual(os.name, osMock.name)
        XCTAssertEqual(os.build, osMock.build)
    }

    func testSendTelemetryMetricWithRUMContext() throws {
        // Given
        let rumContext: RUMCoreContext = .mockRandom()
        let deviceMock: DeviceInfo = .mockRandom()
        let osMock: OperatingSystem = .mockRandom()
        featureScope.contextMock = .mockWith(device: deviceMock, os: osMock)
        featureScope.contextMock.set(additionalContext: rumContext)
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, applicationID: rumContext.applicationID)

        // When
        TelemetryMock(with: receiver).metric(name: .mockRandom(), attributes: mockRandomAttributes(), sampleRate: 100)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first
        XCTAssertEqual(event?.application?.id, rumContext.applicationID)
        XCTAssertEqual(event?.session?.id, rumContext.sessionID)
        XCTAssertEqual(event?.view?.id, rumContext.viewID)
        XCTAssertEqual(event?.action?.id.stringValue, rumContext.userActionID)
        XCTAssertEqual(event?.effectiveSampleRate, 100)
        let device = try XCTUnwrap(event?.telemetry.device)
        XCTAssertEqual(device.model, deviceMock.model)
        XCTAssertEqual(device.brand, deviceMock.brand)
        XCTAssertEqual(device.architecture, deviceMock.architecture)
        let os = try XCTUnwrap(event?.telemetry.os)
        XCTAssertEqual(os.version, osMock.version)
        XCTAssertEqual(os.name, osMock.name)
        XCTAssertEqual(os.build, osMock.build)
    }

    func testSendTelemetryMetricWithRUMContextAndSessionIDOverride() {
        // Given
        let rumContext: RUMCoreContext = .mockRandom()
        featureScope.contextMock.set(additionalContext: rumContext)
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, applicationID: rumContext.applicationID)
        let sessionIDOverride = "session-id-override"

        // When
        var attributes = mockRandomAttributes()
        attributes[SDKMetricFields.sessionIDOverrideKey] = sessionIDOverride
        TelemetryMock(with: receiver).metric(name: .mockRandom(), attributes: attributes, sampleRate: 100)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first
        XCTAssertEqual(event?.application?.id, rumContext.applicationID)
        XCTAssertEqual(event?.session?.id, sessionIDOverride)
        XCTAssertEqual(event?.view?.id, rumContext.viewID)
        XCTAssertEqual(event?.action?.id.stringValue, rumContext.userActionID)
        XCTAssertNil(event?.telemetry.telemetryInfo[SDKMetricFields.sessionIDOverrideKey], "It should delete `sessionIDOverrideKey` from metric attributes")
    }

    func testSendTelemetryMetricWithNoRUMContext() {
        // Given
        let applicationID: String = .mockRandom()
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, applicationID: applicationID)

        // When: no RUM context exists, e.g. the session expired or was stopped
        TelemetryMock(with: receiver).metric(name: .mockRandom(), attributes: mockRandomAttributes(), sampleRate: 100)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first
        XCTAssertEqual(event?.application?.id, applicationID, "It should attribute the metric to the RUM application even with no session")
        XCTAssertNil(event?.session?.id, "It should not report a session ID when no session exists")
    }

    func testMethodCallTelemetryPropagatesAllData() throws {
        // Given
        let deviceMock: DeviceInfo = .mockRandom()
        let osMock: OperatingSystem = .mockRandom()
        featureScope.contextMock = .mockWith(device: deviceMock, os: osMock)
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope)
        let telemetry = TelemetryMock(with: receiver)

        // When
        let operationName = String.mockRandom()
        let callerClass = String.mockRandom()
        let isSuccessful = Bool.random()
        let trace = telemetry.startMethodCalled(operationName: operationName, callerClass: callerClass, headSampleRate: 100)
        Thread.sleep(forTimeInterval: 0.001)
        telemetry.stopMethodCalled(trace, isSuccessful: isSuccessful, tailSampleRate: 100)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first
        XCTAssertEqual(event?.telemetry.message, "[Mobile Metric] Method Called")
        XCTAssertEqual(try XCTUnwrap(event?.telemetry.telemetryInfo[SDKMetricFields.typeKey] as? String), MethodCalledMetric.typeValue)
        XCTAssertEqual(try XCTUnwrap(event?.telemetry.telemetryInfo[MethodCalledMetric.operationName] as? String), operationName)
        XCTAssertEqual(try XCTUnwrap(event?.telemetry.telemetryInfo[MethodCalledMetric.callerClass] as? String), callerClass)
        XCTAssertEqual(try XCTUnwrap(event?.telemetry.telemetryInfo[MethodCalledMetric.isSuccessful] as? Bool), isSuccessful)
        XCTAssertGreaterThan(try XCTUnwrap(event?.telemetry.telemetryInfo[MethodCalledMetric.executionTime] as? Int64), 0)
        let device = try XCTUnwrap(event?.telemetry.device)
        XCTAssertEqual(device.model, deviceMock.model)
        XCTAssertEqual(device.brand, deviceMock.brand)
        XCTAssertEqual(device.architecture, deviceMock.architecture)
        let os = try XCTUnwrap(event?.telemetry.os)
        XCTAssertEqual(os.version, osMock.version)
        XCTAssertEqual(os.name, osMock.name)
        XCTAssertEqual(os.build, osMock.build)
    }

    func testMethodCallTelemetryDroppedWhenSampledOut() {
        // Given
        let receiver = TelemetryReceiver.mockWith(
            featureScope: featureScope,
            dateProvider: RelativeDateProvider(using: .init(timeIntervalSince1970: 0))
        )
        let telemetry = TelemetryMock(with: receiver)

        // When
        let trace = telemetry.startMethodCalled(
            operationName: .mockAny(),
            callerClass: .mockAny(),
            headSampleRate: 0
        )
        telemetry.stopMethodCalled(trace, isSuccessful: true)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryDebugEvent.self).first
        XCTAssertNil(event)
    }

    // MARK: - Usage Telemetry Events

    func testSendTelemetryUsage_trackWebView() {
        // Given
        featureScope.contextMock = .mockWith(source: "ios", sdkVersion: "sdk-version")
        let applicationID: String = .mockRandom()
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, applicationID: applicationID, sampler: .mockKeepAll())

        // When: no RUM context exists, e.g. the session expired or was stopped
        let result = receiver.receive(
            message: .telemetry(.usage(.init(event: .trackWebView, sampleRate: 100))),
            from: NOPDatadogCore()
        )
        XCTAssertTrue(result)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryUsageEvent.self).first
        XCTAssertNotNil(event)
        XCTAssertEqual(event?.effectiveSampleRate, 100)
        XCTAssertEqual(event?.service, "dd-sdk-ios")
        XCTAssertEqual(event?.source, .ios)
        XCTAssertEqual(event?.version, "sdk-version")
        XCTAssertEqual(event?.application?.id, applicationID, "It should attribute the event to the RUM application even with no session")
        guard case .telemetryMobileFeaturesUsage(let usage) = event?.telemetry.usage,
              case .trackWebView = usage else {
            XCTFail("Expected .telemetryMobileFeaturesUsage(.trackWebView)")
            return
        }
    }

    func testSendTelemetryUsage_timeseries() {
        // Given
        featureScope.contextMock = .mockWith(source: "ios", sdkVersion: "sdk-version")
        let receiver = TelemetryReceiver.mockWith(featureScope: featureScope, sampler: .mockKeepAll())

        // When
        let result = receiver.receive(
            message: .telemetry(.usage(.init(event: .timeseries, sampleRate: 100))),
            from: NOPDatadogCore()
        )
        XCTAssertTrue(result)

        // Then
        let event = featureScope.eventsWritten(ofType: TelemetryUsageEvent.self).first
        XCTAssertNotNil(event)
        XCTAssertEqual(event?.effectiveSampleRate, 100)
        XCTAssertEqual(event?.service, "dd-sdk-ios")
        XCTAssertEqual(event?.source, .ios)
        XCTAssertEqual(event?.version, "sdk-version")
        guard case .telemetryMobileFeaturesUsage(let usage) = event?.telemetry.usage,
              case .timeseries = usage else {
            XCTFail("Expected .telemetryMobileFeaturesUsage(.timeseries)")
            return
        }
    }
}
