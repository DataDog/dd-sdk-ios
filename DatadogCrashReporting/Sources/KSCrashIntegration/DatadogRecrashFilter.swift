/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

// swiftlint:disable duplicate_imports
#if COCOAPODS
import KSCrash
#elseif swift(>=6.0)
internal import KSCrashRecording
#else
@_implementationOnly import KSCrashRecording
#endif
// swiftlint:enable duplicate_imports

/// A KSCrash filter that converts recrash reports into the shape of a standard report.
///
/// When the app faults again while KSCrash is writing a crash report, KSCrash writes a recrash report
/// instead: the interrupted original report is nested under `recrash_report`, and the top level only
/// contains `report`, `crash.error` and `crash.crashed_thread`, describing the second fault.
///
/// Like KSCrash's `KSCrashReportFilterAppleFmt`, this filter reports the original crash: it promotes the
/// nested original report to the top level, and fills the sections it misses with the second fault.
/// Standard reports are returned unchanged.
///
/// ## Integration
///
/// This filter must be placed right after `DatadogTypeSafeFilter`, before any other Datadog filter,
/// as subsequent filters (`DatadogMinifyFilter`, `DatadogDiagnosticFilter`, `DatadogCrashReportFilter`)
/// expect the standard report shape.
internal final class DatadogRecrashFilter: NSObject, CrashReportFilter {
    /// Filter the specified reports.
    ///
    /// - Parameters:
    ///   - reports: The reports to process.
    ///   - onCompletion: Block to call when processing is complete.
    func filterReports(
        _ reports: [CrashReport],
        onCompletion: (([CrashReport]?, (Error)?) -> Void)?
    ) {
        do {
            let reports = try reports.map { report in
                // Validate and extract the type-safe report dictionary
                guard let dict = report.untypedValue as? CrashFieldDictionary else {
                    throw CrashReportException(description: "KSCrash report untypedValue is not a CrashDictionary")
                }

                return try AnyCrashReport(unwrap(report: dict))
            }

            onCompletion?(reports, nil)
        } catch {
            onCompletion?(reports, error)
        }
    }

    /// Converts a recrash report into the shape of a standard report.
    ///
    /// - Parameter report: The crash report to convert.
    /// - Returns: The original report with missing sections filled from the second fault,
    ///            or `report` itself if it is not a recrash report.
    /// - Throws: `CrashReportException` if report structure is invalid.
    func unwrap(report: CrashFieldDictionary) throws -> CrashFieldDictionary {
        guard var original: CrashFieldDictionary = try report.valueIfPresent(forKey: .recrashReport) else {
            return report
        }

        // The second fault can interrupt the original report at any point, so any of its sections may be
        // missing. They are filled from the second fault, or left empty, to avoid dropping the crash report.
        var crash: CrashFieldDictionary = try original.valueIfPresent(forKey: .crash) ?? [:]
        if crash[.error] == nil {
            crash[.error] = try report.valueIfPresent(CrashFieldDictionary.self, forKey: .crash, .error)
        }
        if crash[.threads] == nil {
            crash[.threads] = try report.valueIfPresent(CrashFieldDictionary.self, forKey: .crash, .crashedThread).map { [$0] }
        }

        original[.crash] = crash
        original[.report] = original[.report] ?? report[.report]
        original[.system] = original[.system] ?? CrashFieldDictionary()
        original[.binaryImages] = original[.binaryImages] ?? [CrashFieldDictionary]()
        return original
    }
}
