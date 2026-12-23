/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest

@testable import DatadogFlags

/// `RulesRegex` follows the dialect of the Rust `regex` crate, which the server's evaluator uses. The shared regex suite
/// holds the cases, with results from the Rust crate (`RulesSystemTestDataTests.testRegexSuite`). These tests cover only
/// what the suite cannot: the limits of this translator, and the syntax that it rejects on purpose.
final class RulesRegexTests: XCTestCase {
    private func result(_ pattern: String, _ text: String) -> String {
        guard let regex = RulesRegex(pattern: pattern) else {
            return "invalid"
        }
        return regex.matches(text) ? "match" : "no match"
    }

    private func assertRust(_ cases: [(pattern: String, text: String, expected: String)], file: StaticString = #filePath, line: UInt = #line) {
        for (pattern, text, expected) in cases {
            XCTAssertEqual(result(pattern, text), expected, "\(pattern.debugDescription) on \(text.debugDescription)", file: file, line: line)
        }
    }

    /// ICU gets `A ~~ B` as `(A -- B) | (B -- A)`, so each `~~` can double the text of a class. A pattern whose `~~`
    /// copy more than `maximumSymmetricDifferenceCopy` bytes in total is invalid here, although Rust accepts it.
    func testSymmetricDifferenceCopyLimit() {
        func symmetricDifference(of count: Int) -> String {
            "[" + Array(repeating: "a", count: count).joined(separator: "~~") + "]"
        }
        assertRust([
            ("^[[a~~b]~~[b~~c]]$", "a", "match"),
            ("^" + symmetricDifference(of: 8) + "$", "a", "no match"),
            ("^" + symmetricDifference(of: 7) + symmetricDifference(of: 7) + "$", "aa", "match"),
        ])
        // Rust accepts these patterns. The limit counts every class of the pattern.
        XCTAssertEqual(result(symmetricDifference(of: 12), "a"), "invalid")
        XCTAssertEqual(result(symmetricDifference(of: 8) + symmetricDifference(of: 8), "a"), "invalid")
        // The text of 64 operands would not fit in memory, so the check must come before the copy.
        XCTAssertEqual(result(symmetricDifference(of: 64), "a"), "invalid")
    }

    /// Rust accepts up to 250 nested classes, but ICU rejects 100 or more, so those patterns are invalid on the device.
    /// The check must come before the translator's recursion can overflow a 512 KB thread stack, as for a secondary
    /// thread or a dispatch queue.
    func testDeeplyNestedClassesDoNotOverflowTheStack() {
        func nested(_ depth: Int) -> String {
            String(repeating: "[", count: depth) + "a" + String(repeating: "]", count: depth)
        }
        for (depth, expected) in [(99, "match"), (100, "invalid"), (5_000, "invalid")] {
            let done = expectation(description: "depth \(depth)")
            var actual: String?
            let thread = Thread {
                actual = self.result(nested(depth), "a")
                done.fulfill()
            }
            thread.stackSize = 512 * 1_024
            thread.start()
            wait(for: [done], timeout: 30)
            XCTAssertEqual(actual, expected, "depth \(depth)")
        }
    }

    /// ASCII mode `(?-u)` and CRLF mode `(?R)` are valid in Rust, but have no translation. A flag that uses them fails to
    /// parse on the device instead of evaluating differently.
    func testUnsupportedFlags() {
        XCTAssertEqual(result("(?-u)a", "a"), "invalid")
        XCTAssertEqual(result("(?R)a$", "a\r\n"), "invalid")
    }
}
