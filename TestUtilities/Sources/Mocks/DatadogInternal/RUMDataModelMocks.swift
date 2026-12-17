/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

extension RUMSessionState: AnyMockable, RandomMockable {
    public static func mockAny() -> RUMSessionState {
        return mockWith()
    }

    public static func mockRandom() -> RUMSessionState {
        return .init(
            sessionUUID: .mockRandom(),
            isSampled: .mockRandom(),
            isInitialSession: .mockRandom(),
            hasTrackedAnyView: .mockRandom(),
            didStartWithReplay: .mockRandom(),
            hasTimeseries: .mockRandom()
        )
    }

    public static func mockWith(
        sessionUUID: UUID = .mockAny(),
        isSampled: Bool = .mockAny(),
        isInitialSession: Bool = .mockAny(),
        hasTrackedAnyView: Bool = .mockAny(),
        didStartWithReplay: Bool? = .mockAny(),
        hasTimeseries: Bool = false
    ) -> RUMSessionState {
        return RUMSessionState(
            sessionUUID: sessionUUID,
            isSampled: isSampled,
            isInitialSession: isInitialSession,
            hasTrackedAnyView: hasTrackedAnyView,
            didStartWithReplay: didStartWithReplay,
            hasTimeseries: hasTimeseries
        )
    }
}

/// Creates random RUM event.
public func randomRUMEvent() -> RUMDataModel {
    // swiftlint:disable opening_brace
    return oneOf([
        { RUMViewEvent.mockRandom() },
        { RUMActionEvent.mockAny() },
        { RUMResourceEvent.mockRandom() },
        { RUMErrorEvent.mockRandom() },
        { RUMLongTaskEvent.mockRandom() },
        { RUMVitalOperationStepEvent.mockRandom() }
    ])
    // swiftlint:enable opening_brace
}

extension RUMUser: RandomMockable {
    public static func mockRandom() -> RUMUser {
        return RUMUser(
            anonymousId: .mockRandom(),
            email: .mockRandom(),
            id: .mockRandom(),
            name: .mockRandom(),
            usrInfo: mockRandomAttributes()
        )
    }
}

extension RUMAccount: RandomMockable {
    public static func mockRandom() -> Self {
        return .init(
            id: .mockRandom(),
            name: .mockRandom(),
            accountInfo: mockRandomAttributes()
        )
    }
}

extension RUMConnectivity: RandomMockable {
    public static func mockRandom() -> RUMConnectivity {
        return RUMConnectivity(
            cellular: .init(
                carrierName: .mockRandom(),
                technology: .mockRandom()
            ),
            effectiveType: nil,
            interfaces: [.bluetooth, .cellular].randomElements(),
            status: [.connected, .maybe, .notConnected].randomElement()!
        )
    }
}

extension RUMMethod: RandomMockable {
    public static func mockRandom() -> RUMMethod {
        return [.post, .get, .head, .put, .delete, .patch].randomElement()!
    }
}

extension RUMSessionPrecondition: RandomMockable {
    public static func mockRandom() -> RUMSessionPrecondition {
        return [.userAppLaunch, .inactivityTimeout, .maxDuration, .backgroundLaunch, .prewarm, .fromNonInteractiveSession, .explicitStop].randomElement()!
    }
}

extension RUMEventAttributes: RandomMockable {
    public static func mockRandom() -> RUMEventAttributes {
        return .init(contextInfo: mockRandomAttributes())
    }
}

extension Device: AnyMockable, RandomMockable {
    public static func mockAny() -> Device {
        return .mockWith()
    }

    public static func mockWith(
        architecture: String = "arm64e",
        batteryLevel: Double = 1.0,
        brand: String = "Apple",
        brightnessLevel: Double = 1.0,
        locale: String = "en-US",
        model: String = "iPhone10,1",
        name: String = "iPhone",
        powerSavingMode: Bool = false,
        logicalCpuCount: Double = 6,
        totalRam: Double = 2_048,
        type: DeviceType = .mobile
    ) -> Device {
        .init(
            architecture: architecture,
            batteryLevel: batteryLevel,
            brand: brand,
            brightnessLevel: brightnessLevel,
            locale: locale,
            logicalCpuCount: logicalCpuCount,
            model: model,
            name: name,
            powerSavingMode: powerSavingMode,
            totalRam: totalRam,
            type: type
        )
    }

    public static func mockRandom() -> Device {
        .init(
            architecture: .mockRandom(),
            batteryLevel: .mockRandom(),
            brand: .mockRandom(),
            brightnessLevel: .mockRandom(),
            locale: .mockRandom(),
            locales: .mockRandom(),
            model: .mockRandom(),
            name: .mockRandom(),
            powerSavingMode: .mockRandom(),
            timeZone: .mockRandom(),
            type: .mockRandom()
        )
    }
}

extension RUMActionID: RandomMockable {
    public static func mockRandom() -> RUMActionID {
        if Bool.random() {
            return .string(value: .mockRandom())
        } else {
            return .stringsArray(value: .mockRandom())
        }
    }
}

extension RUMActionID {
    public var stringValue: String? {
        switch self {
        case .string(let value):
            return value
        default:
            return nil
        }
    }
}

extension Device.DeviceType: AnyMockable, RandomMockable {
    public static func mockAny() -> Device.DeviceType { .mobile }

    public static func mockRandom() -> Device.DeviceType {
        [.mobile, .desktop, .tablet, .tv, .gamingConsole, .bot, .other].randomElement()!
    }
}

extension OperatingSystem: AnyMockable, RandomMockable {
    public static func mockAny() -> OperatingSystem {
        return .mockWith()
    }

    public static func mockWith(
        name: String = "iOS",
        version: String = "18.2.1",
        build: String = "4SDM23"
    ) -> OperatingSystem {
        return .init(name: name, version: version, build: build)
    }

    public static func mockRandom() -> OperatingSystem {
        return .init(
            name: .mockRandom(length: 5),
            version: .mockRandom(among: .decimalDigits, length: 2),
            build: .mockRandom()
        )
    }
}

extension RUMCITest: RandomMockable {
    public static func mockRandom() -> RUMCITest {
        return .init(testExecutionId: .mockRandom())
    }
}

extension RUMSyntheticsTest: RandomMockable {
    public static func mockRandom() -> RUMSyntheticsTest {
        return .init(
            injected: .mockRandom(),
            resultId: .mockRandom(),
            testId: .mockRandom(),
            syntheticsInfo: [:]
        )
    }
}

extension DDProfiling: RandomMockable {
    public static func mockRandom() -> DDProfiling {
        return .init(
            errorReason: .mockRandom(),
            quotaReason: .mockRandom(),
            status: .mockRandom()
        )
    }
}

extension DDProfiling.ErrorReason: RandomMockable {
    public static func mockRandom() -> DDProfiling.ErrorReason {
        [.notSupportedByBrowser, .failedToLazyLoad, .missingDocumentPolicyHeader, .unexpectedException].randomElement()!
    }
}

extension DDProfiling.Status: RandomMockable {
    public static func mockRandom() -> DDProfiling.Status {
        [.starting, .running, .stopped, .error].randomElement()!
    }
}

extension RUMViewEvent.View.Accessibility: RandomMockable {
    public static func mockRandom() -> RUMViewEvent.View.Accessibility {
        return .init(
            assistiveSwitchEnabled: .mockRandom(),
            assistiveTouchEnabled: .mockRandom(),
            boldTextEnabled: .mockRandom(),
            buttonShapesEnabled: .mockRandom(),
            closedCaptioningEnabled: .mockRandom(),
            grayscaleEnabled: .mockRandom(),
            increaseContrastEnabled: .mockRandom(),
            invertColorsEnabled: .mockRandom(),
            monoAudioEnabled: .mockRandom(),
            onOffSwitchLabelsEnabled: .mockRandom(),
            reduceMotionEnabled: .mockRandom(),
            reduceTransparencyEnabled: .mockRandom(),
            reducedAnimationsEnabled: .mockRandom(),
            rtlEnabled: .mockRandom(),
            screenReaderEnabled: .mockRandom(),
            shakeToUndoEnabled: .mockRandom(),
            shouldDifferentiateWithoutColor: .mockRandom(),
            singleAppModeEnabled: .mockRandom(),
            speakScreenEnabled: .mockRandom(),
            speakSelectionEnabled: .mockRandom(),
            textSize: .mockRandom(),
            videoAutoplayEnabled: .mockRandom()
        )
    }
}

extension RUMViewEvent.View.Performance: RandomMockable {
    public static func mockRandom() -> RUMViewEvent.View.Performance {
        return .init(
            cls: .mockRandom(),
            fbc: .init(timestamp: .mockRandom()),
            fcp: .init(timestamp: .mockRandom()),
            fid: .init(duration: .mockRandom(), targetSelector: .mockRandom(), timestamp: .mockRandom()),
            inp: .init(
                duration: .mockRandom(),
                subParts: .init(
                    inputDelay: .mockRandom(),
                    presentationDelay: .mockRandom(),
                    processingDuration: .mockRandom()
                ),
                targetSelector: .mockRandom(),
                timestamp: .mockRandom()
            ),
            lcp: .init(
                resourceUrl: .mockRandom(),
                subParts: .init(loadDelay: .mockRandom(), loadTime: .mockRandom(), renderDelay: .mockRandom()),
                targetSelector: .mockRandom(),
                timestamp: .mockRandom()
            )
        )
    }
}

extension RUMViewEvent.View.Performance.CLS: RandomMockable {
    public static func mockRandom() -> RUMViewEvent.View.Performance.CLS {
        return .init(
            currentRect: .init(height: .mockRandom(), width: .mockRandom(), x: .mockRandom(), y: .mockRandom()),
            previousRect: .init(height: .mockRandom(), width: .mockRandom(), x: .mockRandom(), y: .mockRandom()),
            score: .mockRandom(),
            targetSelector: .mockRandom(),
            timestamp: .mockRandom()
        )
    }
}

extension RUMViewEvent.DD.Configuration: RandomMockable {
    public static func mockRandom() -> RUMViewEvent.DD.Configuration {
        return .init(
            sessionReplayExperimentalFeatures: ["composition_tree_recording"],
            sessionReplaySampleRate: .mockRandom(min: 0, max: 100),
            sessionSampleRate: .mockRandom(min: 0, max: 100),
            startSessionReplayRecordingManually: nil
        )
    }
}

extension RUMViewEvent.View.SlowFrames: RandomMockable {
    public static func mockRandom() -> RUMViewEvent.View.SlowFrames {
        .init(duration: .mockRandom(), start: .mockRandom())
    }
}

extension RUMViewEvent.View.CustomTimings: AnyMockable {
    public static func mockAny() -> RUMViewEvent.View.CustomTimings {
        return .init(customTimingsInfo: .mockAny())
    }
}

extension RUMViewEvent: RandomMockable {
    public static func mockRandom() -> RUMViewEvent {
        return mockRandomWith()
    }

    /// Produces random `RUMViewEvent` with setting given fields to certain values.
    public static func mockRandomWith(
        sessionID: UUID = .mockRandom(),
        viewID: String = .mockRandom(),
        documentVersion: Int64 = .mockRandom(),
        date: Int64 = .mockRandom(),
        viewIsActive: Bool? = .random(),
        viewTimeSpent: Int64 = .mockRandom(),
        viewURL: String = .mockRandom(),
        crashCount: Int64? = Int64.mockRandom(),
        hasReplay: Bool? = Bool.random(),
        hasTimeseries: Bool? = .random(),
        isMainProcess: Bool? = .random(),
        featureFlags: RUMViewEvent.FeatureFlags? = .init(featureFlagsInfo: ["flag-\(String.mockRandom())": Bool.mockRandom()]),
        slowFrames: [RUMViewEvent.View.SlowFrames]? = .mockRandom()
    ) -> RUMViewEvent {
        return RUMViewEvent(
            dd: .init(
                browserSdkVersion: .mockRandom(),
                cls: .init(devicePixelRatio: .mockRandom()),
                configuration: .mockRandom(),
                documentVersion: documentVersion,
                pageStates: [.init(start: .mockRandom(), state: .active)],
                profiling: .mockRandom(),
                replayStats: .init(recordsCount: .mockRandom(), segmentsCount: .mockRandom(), segmentsTotalRawSize: .mockRandom()),
                sdkName: .mockRandom(),
                session: .init(
                    plan: .plan1,
                    sessionPrecondition: .mockRandom()
                )
            ),
            account: .mockRandom(),
            application: .init(currentLocale: .mockRandom(), id: .mockRandom()),
            buildId: .mockRandom(),
            buildVersion: .mockRandom(),
            ciTest: .mockRandom(),
            connectivity: .mockRandom(),
            container: .init(source: .ios, view: .init(id: .mockRandom())),
            context: .mockRandom(),
            date: date,
            ddtags: .mockRandomDDTags(),
            device: .mockRandom(),
            display: .init(
                scroll: .init(
                    maxDepth: .mockRandom(),
                    maxDepthScrollTop: .mockRandom(),
                    maxScrollHeight: .mockRandom(),
                    maxScrollHeightTime: .mockRandom()
                ),
                viewport: .init(height: .mockRandom(), width: .mockRandom())
            ),
            executionContext: .init(
                id: .mockRandom(),
                name: .mockRandom(),
                type: [.mainProcess, .rendererProcess, .utilityProcess].randomElement()!
            ),
            featureFlags: featureFlags,
            os: .mockRandom(),
            privacy: .init(replayLevel: .allow),
            service: .mockRandom(),
            session: .init(
                hasReplay: hasReplay,
                hasTimeseries: hasTimeseries,
                id: sessionID.uuidString.lowercased(),
                isActive: true,
                isMainProcess: isMainProcess,
                sampledForReplay: .mockRandom(),
                type: .user
            ),
            source: .ios,
            stream: nil,
            synthetics: .mockRandom(),
            tab: nil,
            usr: .mockRandom(),
            version: .mockAny(),
            view: .init(
                accessibility: .mockRandom(),
                action: .init(count: .mockRandom()),
                cpuTicksCount: .mockRandom(),
                cpuTicksPerSecond: .mockRandom(),
                crash: crashCount.map { .init(count: $0) },
                cumulativeLayoutShift: .mockRandom(),
                cumulativeLayoutShiftTargetSelector: .mockRandom(),
                cumulativeLayoutShiftTime: .mockRandom(),
                customTimings: .mockAny(),
                domComplete: .mockRandom(),
                domContentLoaded: .mockRandom(),
                domInteractive: .mockRandom(),
                error: .init(count: .mockRandom()),
                firstByte: .mockRandom(),
                firstContentfulPaint: .mockRandom(),
                firstInputDelay: .mockRandom(),
                firstInputTargetSelector: .mockRandom(),
                firstInputTime: .mockRandom(),
                flutterBuildTime: .init(average: .mockRandom(), max: .mockRandom(), metricMax: .mockRandom(), min: .mockRandom()),
                flutterRasterTime: .init(average: .mockRandom(), max: .mockRandom(), metricMax: .mockRandom(), min: .mockRandom()),
                freezeRate: .mockRandom(),
                frozenFrame: .init(count: .mockRandom()),
                frustration: .init(count: .mockRandom()),
                id: viewID,
                inForegroundPeriods: [
                    .init(
                        duration: .mockRandom(),
                        start: .mockRandom()
                    )
                ],
                interactionToNextPaint: .mockRandom(),
                interactionToNextPaintTargetSelector: .mockRandom(),
                interactionToNextPaintTime: .mockRandom(),
                interactionToNextViewTime: .mockRandom(),
                isActive: viewIsActive,
                isSlowRendered: .mockRandom(),
                jsRefreshRate: .init(average: .mockRandom(), max: .mockRandom(), metricMax: .mockRandom(), min: .mockRandom()),
                largestContentfulPaint: .mockRandom(),
                largestContentfulPaintTargetSelector: .mockRandom(),
                loadEvent: .mockRandom(),
                loadingTime: viewTimeSpent,
                loadingType: .initialLoad,
                longTask: .init(count: .mockRandom()),
                memoryAverage: .mockRandom(),
                memoryMax: .mockRandom(),
                name: .mockRandom(),
                networkSettledTime: .mockRandom(),
                performance: .mockRandom(),
                referrer: .mockRandom(),
                refreshRateAverage: .mockRandom(),
                refreshRateMin: .mockRandom(),
                resource: .init(count: .mockRandom()),
                slowFrames: slowFrames,
                slowFramesRate: .mockRandom(),
                timeSpent: viewTimeSpent,
                url: viewURL
            )
        )
    }
}

extension RUMResourceEvent.DD.Configuration: RandomMockable {
    public static func mockRandom() -> RUMResourceEvent.DD.Configuration {
        .init(sessionReplaySampleRate: .mockRandom(min: 0, max: 100), sessionSampleRate: .mockRandom(min: 0, max: 100))
    }
}

extension RUMResourceEvent: RandomMockable {
    public static func mockRandom() -> RUMResourceEvent {
        return RUMResourceEvent(
            dd: .init(
                browserSdkVersion: nil,
                configuration: .mockRandom(),
                discarded: nil,
                rulePsr: nil,
                session: .init(
                    plan: [.plan1, .plan2].randomElement()!,
                    sessionPrecondition: .mockRandom()
                ),
                spanId: .mockRandom(),
                traceId: .mockRandom()
            ),
            account: .mockRandom(),
            action: .init(id: .mockRandom()),
            application: .init(id: .mockRandom()),
            buildId: nil,
            buildVersion: .mockRandom(),
            ciTest: nil,
            connectivity: .mockRandom(),
            container: nil,
            context: .mockRandom(),
            date: .mockRandom(),
            ddtags: .mockRandomDDTags(),
            device: .mockRandom(),
            display: nil,
            os: .mockRandom(),
            resource: .init(
                connect: .init(duration: .mockRandom(), start: .mockRandom()),
                decodedBodySize: nil,
                deliveryType: nil,
                dns: .init(duration: .mockRandom(), start: .mockRandom()),
                download: .init(duration: .mockRandom(), start: .mockRandom()),
                duration: .mockRandom(),
                encodedBodySize: nil,
                firstByte: .init(duration: .mockRandom(), start: .mockRandom()),
                id: .mockRandom(),
                method: .mockRandom(),
                protocol: nil,
                provider: .init(
                    domain: .mockRandom(),
                    name: .mockRandom(),
                    type: Bool.random() ? .firstParty : nil
                ),
                redirect: .init(duration: .mockRandom(), start: .mockRandom()),
                renderBlockingStatus: nil,
                request: Bool.random() ? .init(decodedBodySize: .mockRandom(), encodedBodySize: .mockRandom()) : nil,
                size: .mockRandom(),
                ssl: .init(duration: .mockRandom(), start: .mockRandom()),
                statusCode: .mockRandom(),
                transferSize: nil,
                type: [.native, .image].randomElement()!,
                url: .mockRandom(),
                worker: nil
            ),
            service: .mockRandom(),
            session: .init(
                hasReplay: nil,
                id: .mockRandom(),
                type: .user
            ),
            source: .ios,
            synthetics: nil,
            usr: .mockRandom(),
            version: .mockAny(),
            view: .init(
                id: .mockRandom(),
                referrer: .mockRandom(),
                url: .mockRandom()
            )
        )
    }
}

extension RUMActionEvent.DD.Configuration: RandomMockable {
    public static func mockRandom() -> RUMActionEvent.DD.Configuration {
        .init(sessionReplaySampleRate: .mockRandom(min: 0, max: 100), sessionSampleRate: .mockRandom(min: 0, max: 100))
    }
}

extension RUMActionEvent: AnyMockable {
    public static func mockAny() -> RUMActionEvent {
        .mockWith()
    }

    public static func mockWith(
        sessionID: UUID = .mockRandom()
    ) -> RUMActionEvent {
        return RUMActionEvent(
            dd: .init(
                action: .init(
                    position: nil,
                    target: .init(
                        height: nil,
                        selector: nil,
                        width: .mockRandom()
                    )
                ),
                browserSdkVersion: nil,
                configuration: .mockRandom(),
                session: .init(
                    plan: [.plan1, .plan2].randomElement()!,
                    sessionPrecondition: .mockRandom()
                )
            ),
            account: .mockRandom(),
            action: .init(
                crash: .init(count: .mockRandom()),
                error: .init(count: .mockRandom()),
                frustration: nil,
                id: .mockRandom(),
                loadingTime: .mockRandom(),
                longTask: .init(count: .mockRandom()),
                resource: .init(count: .mockRandom()),
                target: .init(name: .mockRandom()),
                type: [.tap, .swipe, .scroll].randomElement()!
            ),
            application: .init(id: .mockRandom()),
            buildId: nil,
            buildVersion: .mockRandom(),
            ciTest: nil,
            connectivity: .mockRandom(),
            container: nil,
            context: .mockRandom(),
            date: .mockRandom(),
            ddtags: .mockRandomDDTags(),
            device: .mockRandom(),
            display: nil,
            os: .mockRandom(),
            service: .mockRandom(),
            session: .init(
                hasReplay: nil,
                id: sessionID.uuidString.lowercased(),
                type: .user
            ),
            source: .ios,
            synthetics: nil,
            usr: .mockRandom(),
            version: .mockAny(),
            view: .init(
                id: .mockRandom(),
                inForeground: .random(),
                referrer: .mockRandom(),
                url: .mockRandom()
            )
        )
    }
}

extension RUMErrorEvent.Error.SourceType: RandomMockable {
    public static func mockRandom() -> RUMErrorEvent.Error.SourceType {
        return [.android, .browser, .ios, .reactNative].randomElement()!
    }
}

extension RUMErrorEvent.DD.Configuration: RandomMockable {
    public static func mockRandom() -> RUMErrorEvent.DD.Configuration {
        .init(sessionReplaySampleRate: .mockRandom(min: 0, max: 100), sessionSampleRate: .mockRandom(min: 0, max: 100))
    }
}

extension RUMErrorEvent: RandomMockable {
    public static func mockRandom() -> RUMErrorEvent {
        return RUMErrorEvent(
            dd: .init(
                browserSdkVersion: nil,
                configuration: .mockRandom(),
                session: .init(
                    plan: [.plan1, .plan2].randomElement()!,
                    sessionPrecondition: .mockRandom()
                )
            ),
            account: .mockRandom(),
            action: .init(id: .mockRandom()),
            application: .init(id: .mockRandom()),
            buildId: nil,
            buildVersion: .mockRandom(),
            ciTest: nil,
            connectivity: .mockRandom(),
            container: nil,
            context: .mockRandom(),
            date: .mockRandom(),
            device: .mockRandom(),
            display: nil,
            error: .init(
                binaryImages: nil,
                category: nil,
                csp: nil,
                handling: nil,
                handlingStack: nil,
                id: .mockRandom(),
                isCrash: .random(),
                message: .mockRandom(),
                meta: nil,
                resource: .init(
                    method: .mockRandom(),
                    provider: .init(
                        domain: .mockRandom(),
                        name: .mockRandom(),
                        type: Bool.random() ? .firstParty : nil
                    ),
                    statusCode: .mockRandom(),
                    url: .mockRandom()
                ),
                source: [.source, .network, .custom].randomElement()!,
                sourceType: .mockRandom(),
                stack: .mockRandom(),
                threads: nil,
                timeSinceAppStart: nil,
                type: .mockRandom(),
                wasTruncated: .mockRandom()
            ),
            freeze: nil,
            os: .mockRandom(),
            service: .mockRandom(),
            session: .init(
                hasReplay: nil,
                id: .mockRandom(),
                type: .user
            ),
            source: .ios,
            synthetics: nil,
            usr: .mockRandom(),
            version: .mockAny(),
            view: .init(
                id: .mockRandom(),
                inForeground: .random(),
                referrer: .mockRandom(),
                url: .mockRandom()
            )
        )
    }
}

extension RUMLongTaskEvent.DD.Configuration: RandomMockable {
    public static func mockRandom() -> RUMLongTaskEvent.DD.Configuration {
        return .init(sessionReplaySampleRate: .mockRandom(min: 0, max: 100), sessionSampleRate: .mockRandom(min: 0, max: 100))
    }
}

extension RUMLongTaskEvent: RandomMockable {
    public static func mockRandom() -> RUMLongTaskEvent {
        return RUMLongTaskEvent(
            dd: .init(
                browserSdkVersion: nil,
                configuration: .mockRandom(),
                discarded: nil,
                session: .init(
                    plan: [.plan1, .plan2].randomElement()!,
                    sessionPrecondition: .mockRandom()
                )
            ),
            account: .mockRandom(),
            action: .init(id: .mockRandom()),
            application: .init(id: .mockRandom()),
            buildId: nil,
            buildVersion: .mockRandom(),
            ciTest: nil,
            connectivity: .mockRandom(),
            container: nil,
            context: .mockRandom(),
            date: .mockRandom(),
            ddtags: .mockRandomDDTags(),
            device: .mockRandom(),
            display: nil,
            longTask: .init(
                blockingDuration: nil,
                duration: .mockRandom(),
                entryType: nil,
                firstUiEventTimestamp: nil,
                id: .mockRandom(),
                isFrozenFrame: .mockRandom(),
                renderStart: nil,
                scripts: nil,
                startTime: nil,
                styleAndLayoutStart: nil
            ),
            os: .mockRandom(),
            service: .mockRandom(),
            session: .init(
                hasReplay: false,
                id: .mockRandom(),
                type: .user
            ),
            source: .ios,
            synthetics: nil,
            usr: .mockRandom(),
            version: .mockAny(),
            view: .init(id: .mockRandom(), name: .mockRandom(), referrer: .mockRandom(), url: .mockRandom())
        )
    }
}

extension TelemetryConfigurationEvent: RandomMockable {
    public static func mockRandom() -> TelemetryConfigurationEvent {
        return TelemetryConfigurationEvent(
            dd: .init(),
            action: .init(id: .mockRandom()),
            application: .init(id: .mockRandom()),
            date: .mockRandom(),
            effectiveSampleRate: .mockRandom(),
            experimentalFeatures: nil,
            service: .mockRandom(),
            session: .init(id: .mockRandom()),
            source: .ios,
            telemetry: .init(
                configuration: .init(
                    actionNameAttribute: nil,
                    allowFallbackToLocalStorage: nil,
                    allowUntrustedEvents: nil,
                    appHangThreshold: .mockRandom(),
                    backgroundTasksEnabled: .mockRandom(),
                    batchProcessingLevel: .mockRandom(),
                    batchSize: .mockAny(),
                    batchUploadFrequency: .mockAny(),
                    compressIntakeRequests: nil,
                    defaultPrivacyLevel: .mockAny(),
                    forwardConsoleLogs: nil,
                    forwardErrorsToLogs: nil,
                    forwardReports: nil,
                    initializationType: nil,
                    invTimeThresholdMs: nil,
                    isMainProcess: nil,
                    mobileVitalsUpdatePeriod: .mockRandom(),
                    premiumSampleRate: nil,
                    reactNativeVersion: nil,
                    reactVersion: nil,
                    replaySampleRate: nil,
                    selectedTracingPropagators: nil,
                    sessionPersistence: nil,
                    sessionReplaySampleRate: nil,
                    sessionSampleRate: .mockRandom(),
                    silentMultipleInit: nil,
                    storeContextsAcrossPages: nil,
                    swiftuiActionTrackingEnabled: .mockRandom(),
                    swiftuiViewTrackingEnabled: .mockRandom(),
                    telemetryConfigurationSampleRate: .mockRandom(),
                    telemetrySampleRate: .mockRandom(),
                    telemetryUsageSampleRate: nil,
                    tnsTimeThresholdMs: nil,
                    traceSampleRate: .mockRandom(),
                    trackBackgroundEvents: .mockRandom(),
                    trackCrossPlatformLongTasks: .mockRandom(),
                    trackErrors: .mockRandom(),
                    trackFeatureFlagsForEvents: nil,
                    trackFlutterPerformance: .mockRandom(),
                    trackFrustrations: .mockRandom(),
                    trackInteractions: .mockRandom(),
                    trackLongTask: .mockRandom(),
                    trackNativeErrors: .mockRandom(),
                    trackNativeLongTasks: .mockRandom(),
                    trackNativeViews: .mockRandom(),
                    trackNetworkRequests: .mockRandom(),
                    trackResources: .mockRandom(),
                    trackSessionAcrossSubdomains: nil,
                    trackViewsManually: nil,
                    trackingConsent: nil,
                    useAllowedTracingOrigins: .mockRandom(),
                    useAllowedTracingUrls: nil,
                    useBeforeSend: nil,
                    useClientSideStats: .mockRandom(),
                    useCrossSiteSessionCookie: nil,
                    useExcludedActivityUrls: nil,
                    useFirstPartyHosts: .mockRandom(),
                    useLocalEncryption: .mockRandom(),
                    usePartitionedCrossSiteSessionCookie: .mockRandom(),
                    useProxy: .mockRandom(),
                    useSecureSessionCookie: nil,
                    useTracing: .mockRandom(),
                    useWorkerUrl: nil,
                    viewTrackingStrategy: nil
                ),
                device: .mockRandom(),
                os: .mockRandom(),
                telemetryInfo: [:]
            ),
            version: .mockAny(),
            view: .init(id: .mockRandom())
        )
    }
}

extension RUMTelemetryDevice: RandomMockable {
    public static func mockRandom() -> RUMTelemetryDevice {
        return RUMTelemetryDevice(
            architecture: .mockRandom(),
            brand: .mockRandom(),
            model: .mockRandom()
        )
    }
}

extension RUMTelemetryOperatingSystem: RandomMockable {
    public static func mockRandom() -> RUMTelemetryOperatingSystem {
        return RUMTelemetryOperatingSystem(
            build: .mockRandom(),
            name: .mockRandom(),
            version: .mockRandom()
        )
    }
}

extension RUMVitalOperationStepEvent: RandomMockable {
    public static func mockRandom() -> RUMVitalOperationStepEvent {
        return RUMVitalOperationStepEvent(
            dd: .init(),
            account: .mockRandom(),
            application: .init(id: .mockRandom()),
            context: .mockRandom(),
            date: .mockRandom(),
            session: .init(id: .mockRandom(), type: .user),
            usr: .mockRandom(),
            view: .init(id: .mockRandom(), url: .mockRandom()),
            vital: .mockRandom()
        )
    }
}

extension RUMVitalDurationEvent: RandomMockable {
    public static func mockRandom() -> Self {
        return RUMVitalDurationEvent(
            dd: .init(),
            application: .init(id: .mockRandom()),
            date: .mockRandom(),
            session: .init(id: .mockRandom(), type: .user),
            view: .init(id: .mockRandom(), url: .mockRandom()),
            vital: .mockRandom()
        )
    }
}

extension RUMVitalAppLaunchEvent: RandomMockable, AnyMockable {
    public static func mockRandom() -> Self {
        return RUMVitalAppLaunchEvent(
            dd: .init(),
            account: .mockRandom(),
            application: .init(id: .mockRandom()),
            context: .mockRandom(),
            date: .mockRandom(),
            session: .init(id: .mockRandom(), type: .user),
            usr: .mockRandom(),
            view: .init(id: .mockRandom(), url: .mockRandom()),
            vital: .mockRandom()
        )
    }

    public static func mockAny() -> Self { .mockWith() }

    public static func mockWith(
        dd: DD = .init(),
        account: RUMAccount? = .mockRandom(),
        application: Application = .init(id: .mockAny()),
        context: RUMEventAttributes? = .mockRandom(),
        date: Int64 = .mockAny(),
        session: Session = .init(id: .mockAny(), type: .user),
        usr: RUMUser? = .mockRandom(),
        view: View = .init(id: .mockAny(), url: .mockAny()),
        vital: Vital = .mockAny()
    ) -> Self {
        .init(
            dd: dd,
            account: account,
            application: application,
            context: context,
            date: date,
            session: session,
            usr: usr,
            view: view,
            vital: vital
        )
    }
}

extension RUMVitalDurationEvent.Vital: RandomMockable {
    public static func mockRandom() -> Self {
        .init(
            duration: .mockRandom(),
            id: .mockRandom(),
            name: .mockRandom()
        )
    }
}

extension RUMVitalAppLaunchEvent.Vital: RandomMockable, AnyMockable {
    public static func mockRandom() -> Self {
        .init(
            appLaunchMetric: .mockRandom(),
            duration: .mockRandom(),
            id: .mockRandom(),
            isPrewarmed: .mockRandom(),
            name: .mockRandom(),
            startupType: .mockRandom()
        )
    }

    public static func mockAny() -> Self { .mockWith() }

    public static func mockWith(
        appLaunchMetric: AppLaunchMetric = .ttid,
        duration: Double = .mockAny(),
        id: String = .mockAny(),
        isPrewarmed: Bool? = .mockAny(),
        name: String? = .mockAny(),
        startupType: StartupType? = .coldStart
    ) -> Self {
        .init(
            appLaunchMetric: appLaunchMetric,
            duration: duration,
            id: id,
            isPrewarmed: isPrewarmed,
            name: name,
            startupType: startupType
        )
    }
}

extension RUMVitalAppLaunchEvent.Vital.AppLaunchMetric: RandomMockable {
    public static func mockRandom() -> Self {
        [Self.ttid, .ttfd].randomElement()!
    }
}

extension RUMVitalAppLaunchEvent.Vital.StartupType: RandomMockable {
    public static func mockRandom() -> Self {
        [Self.coldStart, .warmStart].randomElement()!
    }
}

extension RUMVitalOperationStepEvent.Vital: RandomMockable {
    public static func mockRandom() -> RUMVitalOperationStepEvent.Vital {
        return RUMVitalOperationStepEvent.Vital(
            id: .mockRandom(),
            stepType: .mockRandom()
        )
    }
}

extension RUMVitalOperationStepEvent.Vital.StepType: AnyMockable, RandomMockable {
    public static var allCases: [RUMVitalOperationStepEvent.Vital.StepType]
    = [.start, .end, .retry, .update]

    public static func mockAny() -> Self {
        return .start
    }

    public static func mockRandom() -> Self {
        return RUMVitalOperationStepEvent.Vital.StepType.allCases.randomElement()!
    }
}

extension DDProfiling.QuotaReason: RandomMockable {
    public static func mockRandom() -> Self {
        return [
            .quotaOk,
            .quotaExceeded,
            .orgDisabled,
            .backendUnavailable,
            .undefined,
            .timeout,
            .apiError
        ].randomElement()!
    }
}
