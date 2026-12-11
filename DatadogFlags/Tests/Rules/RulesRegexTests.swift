/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest

@testable import DatadogFlags

/// `RulesRegex` follows the dialect of the Rust `regex` crate, which the server's evaluator uses. The expected results
/// come from the Rust `regex` crate at 1.13.1, the version that the shared regex suite pins, not from this SDK.
/// The browser SDK uses JavaScript `RegExp` instead, and only rewrites a leading `(?i)`-style flag group and `[:alnum:]`.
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

    /// The browser rewrites only a leading flag group. Rust accepts flags anywhere, and scoped flags.
    func testInlineFlags() {
        assertRust([
            ("(?i)^admin@", "ADMIN@corp.example", "match"),
            ("a(?i)bc", "aBC", "match"),
            ("a(?i)bc", "ABC", "no match"),
            ("(?i:a)b", "Ab", "match"),
            ("(?i:a)b", "AB", "no match"),
            ("(?i)(?-i:a)", "A", "no match"),
            ("(?m)^beta$", "x\nbeta\ny", "match"),
            ("(?s)a.b", "a\nb", "match"),
            ("(?x) a b # comment", "ab", "match"),
            ("(?x)a\\ b", "a b", "match"),
            ("(?u)\\bma\u{00F1}ana\\b", "llega ma\u{00F1}ana", "match"),
            // Swapping greed does not change whether a match exists.
            ("(?U)a+", "aa", "match"),
            ("(?i-m-s)a", "a", "invalid"),
            ("(?ii)a", "a", "invalid"),
            ("(?i-)a", "a", "invalid"),
            ("(?)a", "a", "invalid"),
        ])
    }

    /// Only `\n` ends a line. Without multi-line mode, `$` matches only at the end: ICU would also match before a final
    /// line feed, and its `.` would not match `\r`.
    func testLinesAndAnchors() {
        assertRust([
            ("abc$", "abc\n", "no match"),
            ("abc$", "abc", "match"),
            ("(?m)abc$", "abc\n", "match"),
            ("(?m)^abc", "x\nabc", "match"),
            ("^abc", "x\nabc", "no match"),
            ("a.b", "a\rb", "match"),
            ("a.b", "a\nb", "no match"),
            ("a.b", "a\u{2028}b", "match"),
            ("a\\z", "a", "match"),
            ("\\Aa", "a", "match"),
        ])
    }

    /// POSIX classes are ASCII-only, where ICU makes them Unicode classes. Set operations work as in Rust.
    func testCharacterClasses() {
        assertRust([
            ("^[[:alnum:]]$", "\u{00E9}", "no match"),
            ("^[[:alnum:]]$", "a", "match"),
            ("^[[:alpha:]]$", "\u{00E9}", "no match"),
            ("^[[:^alpha:]]$", "1", "match"),
            ("^[[:space:]]$", "\u{0B}", "match"),
            ("^[[:punct:]]$", "_", "match"),
            ("^[[:word:]]$", "_", "match"),
            ("(?i)^[[:upper:]]$", "a", "match"),
            ("^[[:foo:]]$", "f", "match"),
            ("^[a-z&&[aeiou]]$", "b", "no match"),
            ("^[a-z--[aeiou]]$", "b", "match"),
            ("^[]a]$", "]", "match"),
            ("^[-a]$", "-", "match"),
            ("^[a-]$", "-", "match"),
            ("^[a-c-e]$", "-", "match"),
            ("^[a--b]$", "a", "match"),
            ("^[a--b]$", "b", "no match"),
            ("^[\\d]$", "\u{0663}", "match"),
            ("^[\\s]$", "\u{00A0}", "match"),
            ("^[\\pL]$", "\u{00E9}", "match"),
            ("^[\\x41-\\x5A]$", "Q", "match"),
            ("^[a-c~~b-d]$", "a", "match"),
            ("^[a-c~~b-d]$", "b", "no match"),
            ("^[a--]$", "a", "match"),
            ("^[a&&]$", "a", "no match"),
            ("[z-a]", "a", "invalid"),
            ("[\\d-z]", "a", "invalid"),
            ("[\\b]", "a", "invalid"),
        ])
    }

    /// In verbose mode, Rust ignores all whitespace in a class: before and after `^`, around the `-` of a range, and
    /// before the `]` after a `-`. An escaped space is still a space.
    func testVerboseWhitespaceInCharacterClasses() {
        assertRust([
            ("(?x)^[  a]$", " ", "no match"),
            ("(?x)^[  a]$", "a", "match"),
            ("(?x)^[ ^a]$", "b", "match"),
            ("(?x)^[ ^a]$", "a", "no match"),
            ("(?x)^[^  a]$", " ", "match"),
            ("(?x)^[a- ]$", "-", "match"),
            ("(?x)^[a- ]$", " ", "no match"),
            ("(?x)^[a  -  c]$", "b", "match"),
            ("(?x)^[a  -  c]$", "-", "no match"),
            ("(?x)^[ - a]$", "-", "match"),
            ("(?x)^[ ] a]$", "]", "match"),
            ("(?x)^[\\ ]$", " ", "match"),
            ("(?x)^[a\\ ]$", " ", "match"),
            ("(?x)[  ]", " ", "invalid"),
            // To find the `]` after a `-`, Rust skips only the `#` of a comment. Here it finds `x`, so `-` starts the
            // range `a-]`, which is invalid.
            ("(?x)^[a- #\n]$", "-", "match"),
            ("(?x)[a- #x\n]", "-", "invalid"),
        ])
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

    /// Escapes. In Rust, `\v` is only a vertical tab, and `\<` and `\>` are word boundaries. ICU reads them differently.
    func testEscapes() {
        assertRust([
            ("\\x41", "A", "match"),
            ("\\x{1F600}", "\u{1F600}", "match"),
            ("\\u{41}", "A", "match"),
            ("\\U{41}", "A", "match"),
            ("^\\v$", "\u{0B}", "match"),
            ("^\\v$", "\n", "no match"),
            ("\\<foo", " foo", "match"),
            ("\\<foo", "afoo", "no match"),
            ("foo\\>", "foox", "no match"),
            ("\\b{start}foo", " foo", "match"),
            ("\\b{start-half}foo", "afoo", "no match"),
            ("\\pN", "5", "match"),
            ("\\p{sc:Greek}", "\u{03B1}", "match"),
            ("\\-", "-", "match"),
            ("\\_", "_", "match"),
            ("^\\w$", "\u{00E9}", "match"),
            ("^\\s$", "\u{85}", "match"),
            ("^\\d$", "\u{FF11}", "match"),
            ("\\bfoo\\b", "\u{00E9}foo", "no match"),
            ("(?i)k", "\u{212A}", "match"),
            ("\\e", "\u{1B}", "invalid"),
            ("a\\Z", "a", "invalid"),
            ("\\Q.\\E", ".", "invalid"),
            ("\\\u{00E9}", "\u{00E9}", "invalid"),
            ("^\\x{D800}$", "a", "invalid"),
        ])
    }

    /// Rust repeats a repetition, so `a*+` is `(?:a*)+`. ICU would read it as possessive. A repeated assertion is the
    /// assertion, or nothing when it can repeat zero times. ICU rejects or mishandles a repeated assertion.
    func testRepetitions() {
        assertRust([
            ("^a{2,3}$", "aaaa", "no match"),
            ("a{ 2 }", "aa", "match"),
            ("a{2}{3}", "aaaaaa", "match"),
            ("a**", "a", "match"),
            ("a*+", "a", "match"),
            ("a+*", "a", "match"),
            ("a{2}{0}", "b", "match"),
            ("a\\b{2}", "a", "match"),
            ("\\b+", "a", "match"),
            ("$+", "", "match"),
            ("^*a", "xa", "match"),
            ("a{,3}", "aa", "invalid"),
            ("a{3,2}", "aaa", "invalid"),
            ("a{", "a{", "invalid"),
            ("*a", "a", "invalid"),
            ("(?i)*a", "a", "invalid"),
        ])
    }

    /// Literals and groups. ICU needs an escape for `}`, and does not know `(?P<name>...)`.
    func testLiteralsAndGroups() {
        assertRust([
            ("^]$", "]", "match"),
            ("^}$", "}", "match"),
            ("^#$", "#", "match"),
            ("^.$", "\u{1F600}", "match"),
            ("(?P<n>a)\\w", "ab", "match"),
            ("(?<n>a)", "a", "match"),
            ("(?<n>a)(?<n>b)", "ab", "invalid"),
            ("(?<1n>a)", "a", "invalid"),
            ("(a|)b", "b", "match"),
            ("()a", "a", "match"),
            ("(a", "a", "invalid"),
            ("a)", "a", "invalid"),
            ("[", "a", "invalid"),
            ("\\", "a", "invalid"),
        ])
    }

    /// Rust accepts an empty pattern, and a pattern that has only flags or a comment. Each matches every string.
    func testEmptyPatterns() {
        assertRust([
            ("", "abc", "match"),
            ("", "", "match"),
            ("(?i)", "abc", "match"),
            ("(?x) # nothing", "abc", "match"),
        ])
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

    /// Syntax that the Rust crate rejects, although JavaScript and ICU accept it.
    func testSyntaxThatTheServerRejects() {
        for pattern in ["(?=a)a", "(?!a)b", "(?<=a)b", "(?<!a)b", "(a)\\1", "(?<a>a)\\k<a>", "(?>a)", "(?#c)a"] {
            XCTAssertEqual(result(pattern, "ab"), "invalid", pattern)
        }
    }

    /// ASCII mode `(?-u)` and CRLF mode `(?R)` are valid in Rust, but have no translation. A flag that uses them fails to
    /// parse on the device instead of evaluating differently.
    func testUnsupportedFlags() {
        XCTAssertEqual(result("(?-u)a", "a"), "invalid")
        XCTAssertEqual(result("(?R)a$", "a\r\n"), "invalid")
    }
}
