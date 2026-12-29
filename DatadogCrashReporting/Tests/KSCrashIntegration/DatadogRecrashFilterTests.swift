/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import KSCrashRecording
@testable import DatadogCrashReporting

class DatadogRecrashFilterTests: XCTestCase {
    // MARK: - Recrash Reports

    func testUnwrap_PromotesOriginalReport() throws {
        // Given
        let filter = DatadogRecrashFilter()
        let json = """
        {
            "report": {"id": "recrash-id"},
            "crash": {
                "error": {"signal": {"name": "SIGBUS"}},
                "crashed_thread": {"index": 5}
            },
            "recrash_report": {
                "report": {"id": "original-id"},
                "binary_images": [{"image_addr": 4096}],
                "system": {"process_name": "MyApp"},
                "crash": {
                    "error": {"signal": {"name": "SIGSEGV"}},
                    "threads": [{"index": 0}]
                },
                "user": {"dd": "🐶"}
            }
        }
        """.data(using: .utf8)!

        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let report = CrashFieldDictionary(from: dict)

        // When
        let unwrapped = try filter.unwrap(report: report)

        // Then
        try XCTAssertEqual(unwrapped.value(forKey: .report, .id), "original-id")
        try XCTAssertEqual(unwrapped.value(forKey: .system, .processName), "MyApp")
        try XCTAssertEqual(unwrapped.value(forKey: .crash, .error, .signal, .name), "SIGSEGV")
        try XCTAssertEqual(unwrapped.value(forKey: .user, .key("dd")), "🐶")

        let binaryImages: [CrashFieldDictionary] = try unwrapped.value(forKey: .binaryImages)
        XCTAssertEqual(binaryImages.count, 1)
        try XCTAssertEqual(binaryImages[0].value(forKey: .imageAddress), 4_096)

        let threads: [CrashFieldDictionary] = try unwrapped.value(forKey: .crash, .threads)
        XCTAssertEqual(threads.count, 1)
        try XCTAssertEqual(threads[0].value(forKey: .index), 0)
    }

    func testUnwrap_FallsBackToSecondFaultWhenOriginalIsIncomplete() throws {
        // Given - the second fault interrupted the original report right after its binary images
        let filter = DatadogRecrashFilter()
        let json = """
        {
            "report": {"id": "recrash-id"},
            "crash": {
                "error": {"signal": {"name": "SIGBUS"}},
                "crashed_thread": {"index": 5}
            },
            "recrash_report": {
                "report": {"id": "original-id"},
                "binary_images": [{"image_addr": 4096}]
            }
        }
        """.data(using: .utf8)!

        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let report = CrashFieldDictionary(from: dict)

        // When
        let unwrapped = try filter.unwrap(report: report)

        // Then
        try XCTAssertEqual(unwrapped.value(forKey: .report, .id), "original-id")
        try XCTAssertEqual(unwrapped.value(forKey: .crash, .error, .signal, .name), "SIGBUS")

        let threads: [CrashFieldDictionary] = try unwrapped.value(forKey: .crash, .threads)
        XCTAssertEqual(threads.count, 1)
        try XCTAssertEqual(threads[0].value(forKey: .index), 5)

        let binaryImages: [CrashFieldDictionary] = try unwrapped.value(forKey: .binaryImages)
        XCTAssertEqual(binaryImages.count, 1)

        let system: CrashFieldDictionary = try unwrapped.value(forKey: .system)
        XCTAssertTrue(system.isEmpty)
    }

    func testUnwrap_FallsBackToSecondFaultWhenOriginalIsEmpty() throws {
        // Given
        let filter = DatadogRecrashFilter()
        let json = """
        {
            "report": {"id": "recrash-id"},
            "crash": {
                "error": {"signal": {"name": "SIGBUS"}},
                "crashed_thread": {"index": 5}
            },
            "recrash_report": {}
        }
        """.data(using: .utf8)!

        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let report = CrashFieldDictionary(from: dict)

        // When
        let unwrapped = try filter.unwrap(report: report)

        // Then
        try XCTAssertEqual(unwrapped.value(forKey: .report, .id), "recrash-id")
        try XCTAssertEqual(unwrapped.value(forKey: .crash, .error, .signal, .name), "SIGBUS")

        let threads: [CrashFieldDictionary] = try unwrapped.value(forKey: .crash, .threads)
        XCTAssertEqual(threads.count, 1)
        try XCTAssertEqual(threads[0].value(forKey: .index), 5)

        let binaryImages: [CrashFieldDictionary] = try unwrapped.value(forKey: .binaryImages)
        XCTAssertTrue(binaryImages.isEmpty)

        let system: CrashFieldDictionary = try unwrapped.value(forKey: .system)
        XCTAssertTrue(system.isEmpty)
    }

    // MARK: - Standard Reports

    func testUnwrap_ReturnsStandardReportUnchanged() throws {
        // Given
        let filter = DatadogRecrashFilter()
        let json = """
        {
            "report": {"id": "original-id"},
            "crash": {
                "error": {"signal": {"name": "SIGSEGV"}},
                "threads": [{"index": 0}]
            }
        }
        """.data(using: .utf8)!

        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let report = CrashFieldDictionary(from: dict)

        // When
        let unwrapped = try filter.unwrap(report: report)

        // Then
        XCTAssertEqual(Set(unwrapped.keys), [.report, .crash])
        try XCTAssertEqual(unwrapped.value(forKey: .report, .id), "original-id")
        try XCTAssertEqual(unwrapped.value(forKey: .crash, .error, .signal, .name), "SIGSEGV")

        let threads: [CrashFieldDictionary] = try unwrapped.value(forKey: .crash, .threads)
        XCTAssertEqual(threads.count, 1)
        try XCTAssertEqual(threads[0].value(forKey: .index), 0)
    }

    // MARK: - Filter Integration

    func testFilterReports_ProcessesReportSuccessfully() throws {
        // Given
        let filter = DatadogRecrashFilter()
        let json = """
        {
            "report": {"id": "recrash-id"},
            "crash": {
                "error": {"signal": {"name": "SIGBUS"}},
                "crashed_thread": {"index": 5}
            },
            "recrash_report": {
                "report": {"id": "original-id"},
                "binary_images": [{"image_addr": 4096}]
            }
        }
        """.data(using: .utf8)!

        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let report = AnyCrashReport(CrashFieldDictionary(from: dict))
        var capturedReports: [CrashReport]?
        var capturedError: Error? = NSError()

        // When
        filter.filterReports([report]) { reports, error in
            capturedReports = reports
            capturedError = error
        }

        // Then
        XCTAssertNil(capturedError)
        XCTAssertEqual(capturedReports?.count, 1)

        let outputDict = try XCTUnwrap(capturedReports?.first?.untypedValue as? CrashFieldDictionary)
        try XCTAssertEqual(outputDict.value(forKey: .report, .id), "original-id")
        let binaryImages: [CrashFieldDictionary] = try outputDict.value(forKey: .binaryImages)
        XCTAssertEqual(binaryImages.count, 1)
    }

    func testFilterReports_ReturnsErrorForInvalidReportType() throws {
        // Given
        let filter = DatadogRecrashFilter()
        let invalidReport = AnyCrashReport("not a dictionary")
        var capturedReports: [CrashReport]? = []
        var capturedError: Error?

        // When
        filter.filterReports([invalidReport]) { reports, error in
            capturedReports = reports
            capturedError = error
        }

        // Then
        XCTAssertNotNil(capturedReports)
        XCTAssertNotNil(capturedError)

        let exception = try XCTUnwrap(capturedError as? CrashReportException)
        XCTAssertTrue(exception.description.contains("not a CrashDictionary"))
    }
}
