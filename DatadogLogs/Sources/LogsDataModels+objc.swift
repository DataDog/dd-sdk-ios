/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

@objc(DDLogEvent)
@objcMembers
@_spi(objc)
public class objc_LogEvent: NSObject {
    internal var swiftModel: LogEvent

    internal init(swiftModel: LogEvent) {
        self.swiftModel = swiftModel
    }

    public var date: Date {
        swiftModel.date
    }

    public var status: objc_LogEventStatus {
        .init(swift: swiftModel.status)
    }

    public var message: String {
        set { swiftModel.message = newValue }
        get { swiftModel.message }
    }

    public var error: objc_LogEventError? {
        if swiftModel.error != nil {
            .init(root: self)
        } else {
            nil
        }
    }

    public var serviceName: String {
        swiftModel.serviceName
    }

    public var environment: String {
        swiftModel.environment
    }

    public var loggerName: String {
        swiftModel.loggerName
    }

    public var loggerVersion: String {
        swiftModel.loggerVersion
    }

    public var threadName: String? {
        swiftModel.threadName
    }

    public var applicationVersion: String {
        swiftModel.applicationVersion
    }

    public var applicationBuildNumber: String {
        swiftModel.applicationBuildNumber
    }

    public var buildId: String? {
        swiftModel.buildId
    }

    public var variant: String? {
        swiftModel.variant
    }

    public var dd: objc_LogEventDd {
        .init(root: self)
    }

    public var device: objc_LogEventDevice {
        .init(root: self)
    }

    public var os: objc_LogEventOperatingSystem {
        .init(root: self)
    }

    public var userInfo: objc_LogEventUserInfo {
        .init(root: self)
    }

    public var accountInfo: objc_LogEventAccountInfo? {
        if swiftModel.accountInfo != nil {
            .init(root: self)
        } else {
            nil
        }
    }

    public var network: objc_LogEventNetworkInfo? {
        if swiftModel.network != nil {
            .init(root: self)
        } else {
            nil
        }
    }

    public var attributes: objc_LogEventAttributes {
        .init(root: self)
    }

    public var tags: [String]? {
        set { swiftModel.tags = newValue }
        get { swiftModel.tags }
    }
}

@objc(DDLogEventStatus)
@_spi(objc)
public enum objc_LogEventStatus: Int {
    internal init(swift: LogEvent.Status) {
        switch swift {
        case .debug: self = .debug
        case .info: self = .info
        case .notice: self = .notice
        case .warn: self = .warn
        case .error: self = .error
        case .critical: self = .critical
        case .emergency: self = .emergency
        }
    }

    internal var toSwift: LogEvent.Status {
        switch self {
        case .debug: return .debug
        case .info: return .info
        case .notice: return .notice
        case .warn: return .warn
        case .error: return .error
        case .critical: return .critical
        case .emergency: return .emergency
        }
    }

    case debug
    case info
    case notice
    case warn
    case error
    case critical
    case emergency
}

@objc(DDLogEventAttributes)
@objcMembers
@_spi(objc)
public class objc_LogEventAttributes: NSObject {
    internal var root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    public var userAttributes: [String: Any] {
        set { root.swiftModel.attributes.userAttributes = newValue.dd.swiftAttributes }
        get { root.swiftModel.attributes.userAttributes.dd.objCAttributes }
    }
}

@objc(DDLogEventUserInfo)
@objcMembers
@_spi(objc)
public class objc_LogEventUserInfo: NSObject {
    internal var root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    public var id: String? {
        root.swiftModel.userInfo.id
    }

    public var name: String? {
        root.swiftModel.userInfo.name
    }

    public var email: String? {
        root.swiftModel.userInfo.email
    }

    public var anonymousId: String? {
        root.swiftModel.userInfo.anonymousId
    }

    public var extraInfo: [String: Any] {
        set { root.swiftModel.userInfo.extraInfo = newValue.dd.swiftAttributes }
        get { root.swiftModel.userInfo.extraInfo.dd.objCAttributes }
    }
}

@objc(DDLogEventAccountInfo)
@objcMembers
@_spi(objc)
public class objc_LogEventAccountInfo: NSObject {
    internal let root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    // swiftlint:disable force_unwrapping
    public var id: String {
        root.swiftModel.accountInfo!.id
    }

    public var name: String? {
        root.swiftModel.accountInfo!.name
    }

    public var extraInfo: [String: Any] {
        set { root.swiftModel.accountInfo!.extraInfo = newValue.dd.swiftAttributes }
        get { root.swiftModel.accountInfo!.extraInfo.dd.objCAttributes }
    }
    // swiftlint:enable force_unwrapping
}

@objc(DDLogEventError)
@objcMembers
@_spi(objc)
public class objc_LogEventError: NSObject {
    internal var root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    public var kind: String? {
        set { root.swiftModel.error?.kind = newValue }
        get { root.swiftModel.error?.kind }
    }

    public var message: String? {
        set { root.swiftModel.error?.message = newValue }
        get { root.swiftModel.error?.message }
    }

    public var stack: String? {
        set { root.swiftModel.error?.stack = newValue }
        get { root.swiftModel.error?.stack }
    }

    public var sourceType: String {
        // swiftlint:disable force_unwrapping
        set { root.swiftModel.error!.sourceType = newValue }
        get { root.swiftModel.error!.sourceType }
        // swiftlint:enable force_unwrapping
    }

    public var fingerprint: String? {
        set { root.swiftModel.error?.fingerprint = newValue }
        get { root.swiftModel.error?.fingerprint }
    }

    public var binaryImages: [objc_LogEventBinaryImage]? {
        set { root.swiftModel.error?.binaryImages = newValue?.map { $0.swiftModel } }
        get { root.swiftModel.error?.binaryImages?.map { objc_LogEventBinaryImage(swiftModel: $0) } }
    }
}

@objc(DDLogEventBinaryImage)
@objcMembers
@_spi(objc)
public class objc_LogEventBinaryImage: NSObject {
    internal let swiftModel: LogEvent.Error.BinaryImage

    internal init(swiftModel: LogEvent.Error.BinaryImage) {
        self.swiftModel = swiftModel
    }

    public var arch: String? {
        swiftModel.arch
    }

    public var isSystem: Bool {
        swiftModel.isSystem
    }

    public var loadAddress: String? {
        swiftModel.loadAddress
    }

    public var maxAddress: String? {
        swiftModel.maxAddress
    }

    public var name: String {
        swiftModel.name
    }

    public var uuid: String {
        swiftModel.uuid
    }
}

@objc(DDLogEventOperatingSystem)
@objcMembers
@_spi(objc)
public class objc_LogEventOperatingSystem: NSObject {
    internal let root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    public var name: String {
        root.swiftModel.os.name
    }

    public var version: String {
        root.swiftModel.os.version
    }

    public var build: String? {
        root.swiftModel.os.build
    }

    public var versionMajor: String {
        root.swiftModel.os.versionMajor
    }
}

@objc(DDLogEventDd)
@objcMembers
@_spi(objc)
public class objc_LogEventDd: NSObject {
    internal let root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    public var device: objc_LogEventDDDevice {
        .init(root: root)
    }
}

@objc(DDLogEventDDDevice)
@objcMembers
@_spi(objc)
public class objc_LogEventDDDevice: NSObject {
    internal let root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    public var architecture: String {
        root.swiftModel.dd.device.architecture
    }
}

@objc(DDLogEventDevice)
@objcMembers
@_spi(objc)
public class objc_LogEventDevice: NSObject {
    internal let root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    public var architecture: String? {
        root.swiftModel.device.architecture
    }

    public var batteryLevel: NSNumber? {
        root.swiftModel.device.batteryLevel as NSNumber?
    }

    public var brand: String? {
        root.swiftModel.device.brand
    }

    public var brightnessLevel: NSNumber? {
        root.swiftModel.device.brightnessLevel as NSNumber?
    }

    public var isLowRam: NSNumber? {
        root.swiftModel.device.isLowRam as NSNumber?
    }

    public var locale: String? {
        root.swiftModel.device.locale
    }

    public var locales: [String]? {
        root.swiftModel.device.locales
    }

    public var logicalCpuCount: NSNumber? {
        root.swiftModel.device.logicalCpuCount as NSNumber?
    }

    public var model: String? {
        root.swiftModel.device.model
    }

    public var name: String? {
        root.swiftModel.device.name
    }

    public var powerSavingMode: NSNumber? {
        root.swiftModel.device.powerSavingMode as NSNumber?
    }

    public var timeZone: String? {
        root.swiftModel.device.timeZone
    }

    public var totalRam: NSNumber? {
        root.swiftModel.device.totalRam as NSNumber?
    }

    public var type: objc_LogEventDeviceDeviceType {
        .init(swift: root.swiftModel.device.type)
    }
}

@objc(DDLogEventDeviceDeviceType)
@_spi(objc)
public enum objc_LogEventDeviceDeviceType: Int {
    internal init(swift: Device.DeviceType?) {
        switch swift {
        case nil: self = .none
        case .mobile?: self = .mobile
        case .desktop?: self = .desktop
        case .tablet?: self = .tablet
        case .tv?: self = .tv
        case .gamingConsole?: self = .gamingConsole
        case .bot?: self = .bot
        case .other?: self = .other
        }
    }

    internal var toSwift: Device.DeviceType? {
        switch self {
        case .none: return nil
        case .mobile: return .mobile
        case .desktop: return .desktop
        case .tablet: return .tablet
        case .tv: return .tv
        case .gamingConsole: return .gamingConsole
        case .bot: return .bot
        case .other: return .other
        }
    }

    case none
    case mobile
    case desktop
    case tablet
    case tv
    case gamingConsole
    case bot
    case other
}

@objc(DDLogEventNetworkInfo)
@objcMembers
@_spi(objc)
public class objc_LogEventNetworkInfo: NSObject {
    internal let root: objc_LogEvent

    internal init(root: objc_LogEvent) {
        self.root = root
    }

    public var connectivity: String {
        // swiftlint:disable force_unwrapping
        root.swiftModel.network!.connectivity.rawValue
        // swiftlint:enable force_unwrapping
    }

    public var simCarrierName: String? {
        root.swiftModel.network?.simCarrier?.name
    }

    public var simCarrierISOCountry: String? {
        root.swiftModel.network?.simCarrier?.isoCountry
    }

    public var simCarrierTechnology: String? {
        root.swiftModel.network?.simCarrier?.technology.rawValue
    }

    public var simCarrierAllowsVoIP: NSNumber? {
        root.swiftModel.network?.simCarrier?.allowsVoIP as NSNumber?
    }

    public var supportsIPv4: NSNumber? {
        root.swiftModel.network?.supportsIPv4 as NSNumber?
    }

    public var supportsIPv6: NSNumber? {
        root.swiftModel.network?.supportsIPv6 as NSNumber?
    }

    public var isExpensive: NSNumber? {
        root.swiftModel.network?.isExpensive as NSNumber?
    }

    public var isConstrained: NSNumber? {
        root.swiftModel.network?.isConstrained as NSNumber?
    }

    public var linkQuality: objc_LogEventLinkQuality {
        .init(swift: root.swiftModel.network?.linkQuality)
    }
}

@objc(DDLogEventLinkQuality)
@_spi(objc)
public enum objc_LogEventLinkQuality: Int {
    internal init(swift: NetworkConnectionInfo.LinkQuality?) {
        switch swift {
        case nil: self = .none
        case .good?: self = .good
        case .minimal?: self = .minimal
        case .moderate?: self = .moderate
        case .unknown?: self = .unknown
        }
    }

    internal var toSwift: NetworkConnectionInfo.LinkQuality? {
        switch self {
        case .none: return nil
        case .good: return .good
        case .minimal: return .minimal
        case .moderate: return .moderate
        case .unknown: return .unknown
        }
    }

    case none
    case good
    case minimal
    case moderate
    case unknown
}
