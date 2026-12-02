/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

extension LogEvent.Network {
    internal init(networkConnectionInfo: NetworkConnectionInfo, carrierInfo: CarrierInfo?) {
        self.connectivity = Self.connectivity(networkConnectionInfo: networkConnectionInfo, carrierInfo: carrierInfo)
        self.simCarrier = carrierInfo.map {
            SimCarrier(
                name: $0.carrierName,
                isoCountry: $0.carrierISOCountryCode,
                technology: $0.radioAccessTechnology,
                allowsVoIP: $0.carrierAllowsVOIP
            )
        }
        self.isExpensive = networkConnectionInfo.isExpensive
        self.isConstrained = networkConnectionInfo.isConstrained
        self.linkQuality = networkConnectionInfo.linkQuality
        self.supportsIPv4 = networkConnectionInfo.supportsIPv4
        self.supportsIPv6 = networkConnectionInfo.supportsIPv6
    }

    // MARK: - Private

    private static func connectivity(networkConnectionInfo: NetworkConnectionInfo, carrierInfo: CarrierInfo?) -> Connectivity {
        guard networkConnectionInfo.reachability != .no else {
            return .notConnected
        }

        // Interfaces are listed in the path's preference order. Skip the ones that don't describe
        // the physical connection (e.g. a VPN tunnel reported as `.other`, or `.loopback`).
        let interface = networkConnectionInfo.availableInterfaces?.first { interface in
            switch interface {
            case .wifi, .wiredEthernet, .cellular: return true
            case .loopback, .other: return false
            }
        }

        switch interface {
        case .wifi:
            return .wifi
        case .wiredEthernet:
            return .ethernet
        case .cellular:
            switch carrierInfo?.radioAccessTechnology {
            case .GPRS, .Edge, .CDMA1x:
                return .cellular2G
            case .WCDMA, .HSDPA, .HSUPA, .CDMAEVDORev0, .CDMAEVDORevA, .CDMAEVDORevB, .eHRPD:
                return .cellular3G
            case .LTE:
                return .cellular4G
            case .unknown, nil:
                return .cellular
            }
        case .loopback, .other, nil:
            return .other
        }
    }
}
