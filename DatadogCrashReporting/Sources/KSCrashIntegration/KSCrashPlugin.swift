/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
@_spi(Internal)
import DatadogInternal

// swiftlint:disable duplicate_imports
#if COCOAPODS
import KSCrash
#elseif swift(>=6.0)
internal import KSCrashRecording
internal import KSCrashFilters
#else
@_implementationOnly import KSCrashRecording
@_implementationOnly import KSCrashFilters
#endif

// Keep this implementation-only. Otherwise, DatadogCrashReportingPrivate becomes a transitive module dependency,
// but it is not distributed as an XCFramework.
#if swift(>=6.0)
internal import DatadogCrashReportingPrivate
#else
@_implementationOnly import DatadogCrashReportingPrivate
#endif
// swiftlint:enable duplicate_imports

/// The implementation of `CrashReportingPlugin`.
/// Pass its instance as the crash reporting plugin for Datadog SDK to enable crash reporting feature.
@objc
internal class KSCrashPlugin: NSObject, CrashReportingPlugin {
    private let store: CrashReportStore
    private let telemetry: Telemetry

    init(_ kscrash: KSCrash = .shared, telemetry: Telemetry = NOPTelemetry()) throws {
        do {
            // In .NET MAUI apps, Mono must handle the faults it recovers from (`NullReferenceException`) before KSCrash
            // reports them as crashes.
            dd_mono_forwarding_capture_previous_handlers()
            try kscrash.install(with: .datadog())
            dd_mono_forwarding_install()
            kscrash.reportStore?.sink = CrashReportFilterPipeline(
                filters: [
                    DatadogTypeSafeFilter(),
                    DatadogMinifyFilter(),
                    DatadogDiagnosticFilter(),
                    DatadogCrashReportFilter(telemetry: telemetry)
                ]
            )
        } catch KSCrashInstallError.alreadyInstalled {
            consolePrint("DatadogCrashReporting error: crash reporting is already installed", .warn)
            telemetry.debug("[KSCrash] already installed")
        } catch {
            telemetry.error("[KSCrash] Fails installation", error: error)
            throw error
        }

        guard let store = kscrash.reportStore else {
            throw CrashReportException(description: "[KSCrash] Report store should exist after installation")
        }

        self.telemetry = telemetry
        self.store = store
        super.init()
    }

    // MARK: - CrashReportingPlugin

    func readPendingCrashReport(completion: @escaping (DDCrashReport?) -> Bool) {
        self.store.sendAllReports { reports, error in
            do {
                if let error {
                    throw error
                }

                guard let report = reports?.first else {
                    _ = completion(nil)
                    return
                }

                guard let report = report.untypedValue as? DDCrashReport else {
                    throw CrashReportException(description: "Report is not of type DDCrashReport")
                }

                if completion(report) {
                    self.store.deleteAllReports()
                }
            } catch {
                _ = completion(nil)
                self.store.deleteAllReports()
                consolePrint("🔥 DatadogCrashReporting error: failed to load crash report: \(error)", .error)
                self.telemetry.error("[KSCrash] Fails to load crash report", error: error)
            }
        }
    }

    func inject(context: Data) {
        let contextString = String(decoding: context, as: UTF8.self)
        contextString.withCString {
            kscrash_setUserInfoJSON($0)
        }
    }

    var backtraceReporter: BacktraceReporting? { KSCrashBacktrace(telemetry: telemetry) }
}

extension KSCrashConfiguration {
    /// Creates the KSCrash configuration used by Datadog.
    ///
    /// Examples of crash report directories:
    /// - iOS, tvOS and visionOS: `~/Library/Caches/com.datadoghq.crash-reporting/v2`
    /// - A macOS app with the bundle identifier `com.example.app`: `~/Library/Caches/com.example.app/com.datadoghq.crash-reporting/v2`
    /// - The macOS executable `/usr/local/bin/my-tool`: `~/Library/Caches/my-tool-1580418da936ba67/com.datadoghq.crash-reporting/v2`
    ///
    /// - Parameter bundle: The app bundle. On macOS, crash reports are stored in the app's subdirectory of `~/Library/Caches`.
    static func datadog(bundle: Bundle = .main) throws -> KSCrashConfiguration {
        let version = "v2"

        guard let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw CrashReportException(description: "Cannot obtain `/Library/Caches/` url.")
        }

        #if os(macOS)
        // Apps that are not sandboxed share `~/Library/Caches`, so each app keeps its crash reports in its own subdirectory.
        let path = "\(bundle.dd.appDirectoryName)/com.datadoghq.crash-reporting/\(version)"
        #else
        let path = "com.datadoghq.crash-reporting/\(version)"
        #endif
        let directory = cache.appendingPathComponent(path, isDirectory: true)

        let config = KSCrashConfiguration()
        config.installPath = directory.path
        // Disable `.mackException` monitor. The choice of `.BSD` (.signal) over `.mach` is well discussed here:
        // https://github.com/microsoft/PLCrashReporter/blob/7f27b272d5ff0d6650fc41317127bb2378ed6e88/Source/CrashReporter.h#L238-L363
        config.monitors = [.signal, .cppException, .nsException, .system]
        config.reportStoreConfiguration.maxReportCount = 1
        config.reportStoreConfiguration.reportCleanupPolicy = .never
        // Disable swapping the `__cxa_throw` function as it can cause process termination
        // in some setups when C++ exceptions are thrown.
        // See https://github.com/DataDog/dd-sdk-ios/issues/2659
        config.enableSwapCxaThrow = false
        return config
    }
}
