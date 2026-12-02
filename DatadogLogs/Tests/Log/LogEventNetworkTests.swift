/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogLogs

class LogEventNetworkTests: XCTestCase {
    private func connectivity(
        reachability: NetworkConnectionInfo.Reachability,
        interfaces: [NetworkConnectionInfo.Interface]?,
        carrierInfo: CarrierInfo? = nil
    ) -> LogEvent.Network.Connectivity {
        let connection = NetworkConnectionInfo(
            reachability: reachability,
            availableInterfaces: interfaces,
            supportsIPv4: nil,
            supportsIPv6: nil,
            isExpensive: nil,
            isConstrained: nil
        )
        return LogEvent.Network(networkConnectionInfo: connection, carrierInfo: carrierInfo).connectivity
    }

    func testReachabilityNo_isNotConnected() {
        XCTAssertEqual(connectivity(reachability: .no, interfaces: [.wifi]), .notConnected)
    }

    func testWifiFirst_isWifi() {
        XCTAssertEqual(connectivity(reachability: .yes, interfaces: [.wifi, .cellular]), .wifi)
    }

    func testWiredEthernet_isEthernet() {
        XCTAssertEqual(connectivity(reachability: .yes, interfaces: [.wiredEthernet]), .ethernet)
    }

    func testCellularRadioTechnologies() {
        let expected: [CarrierInfo.RadioAccessTechnology: LogEvent.Network.Connectivity] = [
            .GPRS: .cellular2G,
            .Edge: .cellular2G,
            .CDMA1x: .cellular2G,
            .WCDMA: .cellular3G,
            .HSDPA: .cellular3G,
            .HSUPA: .cellular3G,
            .CDMAEVDORev0: .cellular3G,
            .CDMAEVDORevA: .cellular3G,
            .CDMAEVDORevB: .cellular3G,
            .eHRPD: .cellular3G,
            .LTE: .cellular4G,
            .unknown: .cellular
        ]
        XCTAssertEqual(expected.count, CarrierInfo.RadioAccessTechnology.allCases.count)

        for (technology, connectivity) in expected {
            let carrier = CarrierInfo.mockWith(radioAccessTechnology: technology)
            XCTAssertEqual(
                self.connectivity(reachability: .yes, interfaces: [.cellular], carrierInfo: carrier),
                connectivity,
                "Unexpected connectivity for \(technology)"
            )
        }
    }

    func testNonPhysicalInterfaceListedFirst_isSkipped() {
        // e.g. a VPN tunnel (`.other`) listed before the physical interface
        XCTAssertEqual(connectivity(reachability: .yes, interfaces: [.other, .wifi]), .wifi)
    }

    func testLoopbackListedFirst_isSkipped() {
        let carrier = CarrierInfo.mockWith(radioAccessTechnology: .LTE)
        XCTAssertEqual(connectivity(reachability: .yes, interfaces: [.loopback, .cellular], carrierInfo: carrier), .cellular4G)
    }

    func testReachabilityMaybe_usesInterfaces() {
        XCTAssertEqual(connectivity(reachability: .maybe, interfaces: [.wifi]), .wifi)
    }

    func testCellularWithoutCarrier_isCellular_andNoSimCarrier() {
        let connection = NetworkConnectionInfo.mockWith(reachability: .yes, availableInterfaces: [.cellular])

        let info = LogEvent.Network(networkConnectionInfo: connection, carrierInfo: nil)

        XCTAssertEqual(info.connectivity, .cellular)
        XCTAssertNil(info.simCarrier)
    }

    func testMaybeWithoutInterfaces_isOther() {
        XCTAssertEqual(connectivity(reachability: .maybe, interfaces: nil), .other)
        XCTAssertEqual(connectivity(reachability: .yes, interfaces: [.loopback]), .other)
        XCTAssertEqual(connectivity(reachability: .yes, interfaces: [.other]), .other)
    }

    func testCopiesExtrasAndCarrierName() {
        let connection = NetworkConnectionInfo(
            reachability: .yes,
            availableInterfaces: [.cellular],
            supportsIPv4: true,
            supportsIPv6: false,
            isExpensive: true,
            isConstrained: false,
            linkQuality: .moderate
        )
        let carrier = CarrierInfo.mockWith(carrierName: "mock-carrier")

        let info = LogEvent.Network(networkConnectionInfo: connection, carrierInfo: carrier)

        XCTAssertEqual(info.isExpensive, connection.isExpensive)
        XCTAssertEqual(info.isConstrained, connection.isConstrained)
        XCTAssertEqual(info.linkQuality, connection.linkQuality)
        XCTAssertEqual(info.supportsIPv4, connection.supportsIPv4)
        XCTAssertEqual(info.supportsIPv6, connection.supportsIPv6)
        XCTAssertEqual(info.simCarrier?.name, carrier.carrierName)
        XCTAssertEqual(info.simCarrier?.isoCountry, carrier.carrierISOCountryCode)
        XCTAssertEqual(info.simCarrier?.technology, carrier.radioAccessTechnology)
        XCTAssertEqual(info.simCarrier?.allowsVoIP, carrier.carrierAllowsVOIP)
    }
}
