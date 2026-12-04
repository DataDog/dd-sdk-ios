/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@_spi(objc)
@testable import DatadogLogs

class LogsDataModels_objcTests: XCTestCase {
    func testSwiftDDDevice_isEqualToObjCDDDevice() throws {
        // Given
        let swiftDevice: Device = .mockRandom()
        let objcLogEvent = objc_LogEvent(swiftModel: .mockWith(device: swiftDevice))
        let objcDDDevice = objc_LogEventDDDevice(root: objcLogEvent)

        // Then
        XCTAssertEqual(swiftDevice.architecture, objcDDDevice.architecture)
        XCTAssertEqual(swiftDevice.architecture, objcLogEvent.dd.device.architecture)
    }

    func testSwiftDevice_isEqualToObjCDevice() throws {
        // Given
        let swiftDevice: Device = .mockRandom()
        let objcLogEvent = objc_LogEvent(swiftModel: .mockWith(device: swiftDevice))
        let objcDevice = objc_LogEventDevice(root: objcLogEvent)

        // Then
        XCTAssertEqual(swiftDevice.architecture, objcDevice.architecture)
        XCTAssertEqual(swiftDevice.batteryLevel, objcDevice.batteryLevel?.doubleValue)
        XCTAssertEqual(swiftDevice.brand, objcDevice.brand)
        XCTAssertEqual(swiftDevice.brightnessLevel, objcDevice.brightnessLevel?.doubleValue)
        XCTAssertEqual(swiftDevice.isLowRam, objcDevice.isLowRam?.boolValue)
        XCTAssertEqual(swiftDevice.locale, objcDevice.locale)
        XCTAssertEqual(swiftDevice.locales, objcDevice.locales)
        XCTAssertEqual(swiftDevice.logicalCpuCount, objcDevice.logicalCpuCount?.doubleValue)
        XCTAssertEqual(swiftDevice.model, objcDevice.model)
        XCTAssertEqual(swiftDevice.name, objcDevice.name)
        XCTAssertEqual(swiftDevice.powerSavingMode, objcDevice.powerSavingMode?.boolValue)
        XCTAssertEqual(swiftDevice.timeZone, objcDevice.timeZone)
        XCTAssertEqual(swiftDevice.totalRam, objcDevice.totalRam?.doubleValue)
        XCTAssertEqual(swiftDevice.type, objcDevice.type.toSwift)
    }

    func testSwiftNetwork_isEqualToObjCNetwork() throws {
        // Given
        let swiftNetwork = LogEvent.Network(
            networkConnectionInfo: .mockWith(
                reachability: .yes,
                availableInterfaces: [.wifi],
                supportsIPv4: true,
                supportsIPv6: false,
                isExpensive: false,
                isConstrained: true,
                linkQuality: .good
            ),
            carrierInfo: .mockWith(carrierName: "Carrier", carrierISOCountryCode: "US", carrierAllowsVOIP: true, radioAccessTechnology: .LTE)
        )
        let objcLogEvent = objc_LogEvent(swiftModel: .mockWith(network: swiftNetwork))
        let objcNetwork = try XCTUnwrap(objcLogEvent.network)

        // Then
        XCTAssertEqual(objcNetwork.connectivity, "network_wifi")
        XCTAssertEqual(objcNetwork.simCarrierName, "Carrier")
        XCTAssertEqual(objcNetwork.simCarrierISOCountry, "US")
        XCTAssertEqual(objcNetwork.simCarrierTechnology, "LTE")
        XCTAssertEqual(objcNetwork.simCarrierAllowsVoIP, true)
        XCTAssertEqual(objcNetwork.supportsIPv4, true)
        XCTAssertEqual(objcNetwork.supportsIPv6, false)
        XCTAssertEqual(objcNetwork.isExpensive, false)
        XCTAssertEqual(objcNetwork.isConstrained, true)
        XCTAssertEqual(objcNetwork.linkQuality, .good)
    }

    func testObjCNetwork_isNilWhenSwiftNetworkIsNil() throws {
        let objcLogEvent = objc_LogEvent(swiftModel: .mockWith(network: nil))
        XCTAssertNil(objcLogEvent.network)
    }

    func testObjCNetwork_omitsUnavailableValues() throws {
        // Given
        let swiftNetwork = LogEvent.Network(
            networkConnectionInfo: NetworkConnectionInfo(
                reachability: .no,
                availableInterfaces: nil,
                supportsIPv4: nil,
                supportsIPv6: nil,
                isExpensive: nil,
                isConstrained: nil,
                linkQuality: nil
            ),
            carrierInfo: nil
        )
        let objcNetwork = try XCTUnwrap(objc_LogEvent(swiftModel: .mockWith(network: swiftNetwork)).network)

        // Then
        XCTAssertEqual(objcNetwork.connectivity, "network_not_connected")
        XCTAssertNil(objcNetwork.simCarrierName)
        XCTAssertNil(objcNetwork.simCarrierISOCountry)
        XCTAssertNil(objcNetwork.simCarrierTechnology)
        XCTAssertNil(objcNetwork.simCarrierAllowsVoIP)
        XCTAssertNil(objcNetwork.supportsIPv4)
        XCTAssertNil(objcNetwork.supportsIPv6)
        XCTAssertNil(objcNetwork.isExpensive)
        XCTAssertNil(objcNetwork.isConstrained)
        XCTAssertEqual(objcNetwork.linkQuality, .none)
    }
}
