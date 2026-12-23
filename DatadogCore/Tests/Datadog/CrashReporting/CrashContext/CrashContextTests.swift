/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import DatadogInternal
import DatadogRUM
import TestUtilities

@testable import DatadogCore
@testable import DatadogCrashReporting

class CrashContextTests: XCTestCase {
    /// This must be the exact encoder used to encode `CrashContext` in production code.
    private let encoder = CrashReportingFeature.crashContextEncoder
    /// This must be the exact decoder used to decode `CrashContext` in production code.
    private let decoder = CrashReportingFeature.crashContextDecoder

    func testGivenContextWithTrackingConsentSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomConsent: TrackingConsent = .mockRandom()

        // Given
        let context: CrashContext = .mockWith(trackingConsent: randomConsent)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        XCTAssertEqual(deserializedContext.trackingConsent, randomConsent)
    }

    func testGivenContextWithLastRUMViewEventSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomRUMViewEvent: RUMViewEvent = .mockRandom()

        // Given
        let context: CrashContext = .mockWith(lastRUMViewEvent: randomRUMViewEvent)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        DDAssertJSONEqual(
            try XCTUnwrap(deserializedContext.lastRUMViewEvent).decode(RUMViewEvent.self),
            randomRUMViewEvent
        )
    }

    func testGivenContextWithLastRUMSessionStateSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomRUMSessionState: RUMSessionState? = Bool.random() ? .mockRandom() : nil

        // Given
        let context: CrashContext = .mockWith(lastRUMSessionState: randomRUMSessionState)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        DDAssertJSONEqual(
            deserializedContext.lastRUMSessionState,
            randomRUMSessionState
        )
    }

    func testGivenContextWithLastRUMAttributesSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomRUMAttributes: RUMEventAttributes? = Bool.random() ? .mockRandom() : nil

        // Given
        let context: CrashContext = .mockWith(lastRUMAttributes: randomRUMAttributes)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        DDAssertJSONEqual(
            deserializedContext.lastRUMAttributes,
            randomRUMAttributes
        )
    }

    func testGivenContextWithLastLogttributesSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomLogAttributes: LogEventAttributes? = Bool.random() ? .mockRandom() : nil

        // Given
        let context: CrashContext = .mockWith(lastLogAttributes: randomLogAttributes)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        DDAssertJSONEqual(
            deserializedContext.lastLogAttributes,
            randomLogAttributes
        )
    }

    func testGivenContextWithUserInfoSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomUserInfo: UserInfo = .mockRandom()

        // Given
        let context: CrashContext = .mockWith(userInfo: randomUserInfo)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        XCTAssertEqual(deserializedContext.userInfo?.id, randomUserInfo.id)
        XCTAssertEqual(deserializedContext.userInfo?.name, randomUserInfo.name)
        XCTAssertEqual(deserializedContext.userInfo?.email, randomUserInfo.email)

        DDAssertJSONEqual(
            deserializedContext.userInfo!.extraInfo.mapValues { AnyEncodable($0) },
            randomUserInfo.extraInfo.mapValues { AnyEncodable($0) }
        )
    }

    func testGivenContextWithNetworkConnectionInfoSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomNetworkConnectionInfo: NetworkConnectionInfo = .mockRandom()

        // Given
        let context: CrashContext = .mockWith(networkConnectionInfo: randomNetworkConnectionInfo)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        XCTAssertEqual(deserializedContext.networkConnectionInfo, randomNetworkConnectionInfo)
    }

    func testGivenContextWithCarrierInfoSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomCarrierInfo: CarrierInfo = .mockRandom()

        // Given
        let context: CrashContext = .mockWith(carrierInfo: randomCarrierInfo)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        XCTAssertEqual(deserializedContext.carrierInfo, randomCarrierInfo)
    }

    func testGivenContextWithIsAppInForeground_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomIsAppInForeground: Bool = .mockRandom()

        // Given
        let context: CrashContext = .mockWith(lastIsAppInForeground: randomIsAppInForeground)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        XCTAssertEqual(deserializedContext.lastIsAppInForeground, randomIsAppInForeground)
    }

    func testGivenContextWithAppLaunchDate_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomDate: Date = .mockRandom()

        // Given
        let context: CrashContext = .mockWith(appLaunchDate: randomDate)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        XCTAssertEqual(
            deserializedContext.appLaunchDate!.timeIntervalSince1970,
            randomDate.timeIntervalSince1970,
            accuracy: 0.001 // assert with ms precision as we encode dates as ISO8601 string which is lossfull
        )
    }

    func testGivenContextWithApplicationBundleTypeSet_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        let randomBundleType: BundleType = .mockRandom()

        // Given
        let context: CrashContext = .mockWith(applicationBundleType: randomBundleType)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        XCTAssertEqual(deserializedContext.applicationBundleType, randomBundleType)
    }

    func testGivenContextEncodedWithoutApplicationBundleType_whenItGetsDecoded_thenItDefaultsToIOSApp() throws {
        // Given
        // Simulate a `CrashContext` persisted by a prior SDK version, before `applicationBundleType` existed.
        let context: CrashContext = .mockWith(applicationBundleType: .iOSAppExtension)
        var serializedContext = try JSONSerialization.jsonObject(with: encoder.encode(context)) as? [String: Any]
        serializedContext?.removeValue(forKey: "applicationBundleType")
        let legacyData = try JSONSerialization.data(withJSONObject: serializedContext as Any)

        // When
        let deserializedContext = try decoder.decode(CrashContext.self, from: legacyData)

        // Then
        XCTAssertEqual(deserializedContext.applicationBundleType, .iOSApp)
    }

    func testGivenContextWithRUMSessionStopped_whenItGetsEncoded_thenTheValueIsPreservedAfterDecoding() throws {
        // Given
        let context: CrashContext = .mockWith(isRUMSessionStopped: true)

        // When
        let serializedContext = try encoder.encode(context)

        // Then
        let deserializedContext = try decoder.decode(CrashContext.self, from: serializedContext)
        XCTAssertTrue(deserializedContext.isRUMSessionStopped)
    }

    func testGivenContextEncodedWithoutRUMSessionStopped_whenItGetsDecoded_thenItDefaultsToFalse() throws {
        // Given
        // Simulate a `CrashContext` persisted by a prior SDK version, before `isRUMSessionStopped` existed.
        let context: CrashContext = .mockWith(isRUMSessionStopped: true)
        var serializedContext = try JSONSerialization.jsonObject(with: encoder.encode(context)) as? [String: Any]
        XCTAssertNotNil(serializedContext?.removeValue(forKey: "isRUMSessionStopped"))
        let legacyData = try JSONSerialization.data(withJSONObject: serializedContext as Any)

        // When
        let deserializedContext = try decoder.decode(CrashContext.self, from: legacyData)

        // Then
        XCTAssertFalse(deserializedContext.isRUMSessionStopped)
    }

    func testGivenSessionStateEncodedWithoutHasTimeseries_whenItGetsDecoded_thenItDefaultsToFalse() throws {
        // Given
        // Simulate a `RUMSessionState` persisted by a prior SDK version, before `hasTimeseries` existed.
        let context: CrashContext = .mockWith(lastRUMSessionState: .mockWith(hasTimeseries: true))
        var serializedContext = try JSONSerialization.jsonObject(with: encoder.encode(context)) as? [String: Any]
        var serializedSessionState = serializedContext?["lastRUMSessionState"] as? [String: Any]
        serializedSessionState?.removeValue(forKey: "hasTimeseries")
        serializedContext?["lastRUMSessionState"] = serializedSessionState
        let legacyData = try JSONSerialization.data(withJSONObject: serializedContext as Any)

        // When
        let deserializedContext = try decoder.decode(CrashContext.self, from: legacyData)

        // Then
        XCTAssertEqual(deserializedContext.lastRUMSessionState?.hasTimeseries, false)
    }
}
