/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal

@testable import DatadogTrace

class SpanSanitizerTests: XCTestCase {
    func testWhenAttributeNameExceeds10NestedLevels_itIsEscapedByUnderscore() {
        let span = SpanEvent.mockWith(
            userInfo: .mockWith(
                extraInfo: [
                    "extra-info-one": .mockAny(),
                    "extra-info-one.two": .mockAny(),
                    "extra-info-one.two.three": .mockAny(),
                    "extra-info-one.two.three.four": .mockAny(),
                    "extra-info-one.two.three.four.five": .mockAny(),
                    "extra-info-one.two.three.four.five.six": .mockAny(),
                    "extra-info-one.two.three.four.five.six.seven": .mockAny(),
                    "extra-info-one.two.three.four.five.six.seven.eight": .mockAny(),
                    "extra-info-one.two.three.four.five.six.seven.eight.nine": .mockAny(),
                    "extra-info-one.two.three.four.five.six.seven.eight.nine.ten": .mockAny(),
                    "extra-info-one.two.three.four.five.six.seven.eight.nine.ten.eleven": .mockAny(),
                    "extra-info-one.two.three.four.five.six.seven.eight.nine.ten.eleven.twelve": .mockAny(),
                ]
            ),
            tags: [
                "tag-one": .mockAny(),
                "tag-one.two": .mockAny(),
                "tag-one.two.three": .mockAny(),
                "tag-one.two.three.four": .mockAny(),
                "tag-one.two.three.four.five": .mockAny(),
                "tag-one.two.three.four.five.six": .mockAny(),
                "tag-one.two.three.four.five.six.seven": .mockAny(),
                "tag-one.two.three.four.five.six.seven.eight": .mockAny(),
                "tag-one.two.three.four.five.six.seven.eight.nine": .mockAny(),
                "tag-one.two.three.four.five.six.seven.eight.nine.ten": .mockAny(),
                "tag-one.two.three.four.five.six.seven.eight.nine.ten.eleven": .mockAny(),
                "tag-one.two.three.four.five.six.seven.eight.nine.ten.eleven.twelve": .mockAny(),
            ]
        )

        // When
        let sanitized = SpanSanitizer(reservesStatsTags: .mockRandom()).sanitize(span: span)

        // Then
        XCTAssertEqual(sanitized.userInfo.extraInfo.count, 12)
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four.five"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four.five.six"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four.five.six.seven"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four.five.six.seven.eight"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four.five.six.seven.eight.nine"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four.five.six.seven.eight.nine.ten"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four.five.six.seven.eight.nine.ten_eleven"])
        XCTAssertNotNil(sanitized.userInfo.extraInfo["extra-info-one.two.three.four.five.six.seven.eight.nine.ten_eleven_twelve"])

        XCTAssertEqual(sanitized.tags.count, 12)
        XCTAssertNotNil(sanitized.tags["tag-one"])
        XCTAssertNotNil(sanitized.tags["tag-one.two"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four.five"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four.five.six"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four.five.six.seven"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four.five.six.seven.eight"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four.five.six.seven.eight.nine"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four.five.six.seven.eight.nine.ten"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four.five.six.seven.eight.nine.ten_eleven"])
        XCTAssertNotNil(sanitized.tags["tag-one.two.three.four.five.six.seven.eight.nine.ten_eleven_twelve"])
    }

    func testWhenNumberOfAttributesExceedsLimit_itDropsExtraOnes() {
        let halfTheLimit = Int(Double(AttributesSanitizer.Constraints.maxNumberOfAttributes) * 0.5)
        let twiceTheLimit = AttributesSanitizer.Constraints.maxNumberOfAttributes * 2

        let numberOfUserExtraAttributes: Int = .random(in: halfTheLimit...twiceTheLimit)
        let numberOfTags: Int = .random(in: halfTheLimit...twiceTheLimit)

        let mockUserExtraAttributes = (0..<numberOfUserExtraAttributes).map { index in
            ("extra-info-\(index)", String.mockAny())
        }
        let mockTags = (0..<numberOfTags).map { index in
            ("tag-\(index)", String.mockAny())
        }

        let span = SpanEvent.mockWith(
            userInfo: .mockWith(
                extraInfo: Dictionary(uniqueKeysWithValues: mockUserExtraAttributes)
            ),
            tags: Dictionary(uniqueKeysWithValues: mockTags)
        )

        // When
        let sanitized = SpanSanitizer(reservesStatsTags: .mockRandom()).sanitize(span: span)

        // Then
        // `meta.usr.*` and `meta.*` are flattened into the same JSON object, so they share the limit.
        XCTAssertEqual(
            sanitized.userInfo.extraInfo.count + sanitized.tags.count,
            AttributesSanitizer.Constraints.maxNumberOfAttributes
        )
        XCTAssertTrue(
            sanitized.userInfo.extraInfo.count >= sanitized.tags.count,
            "If number of attributes needs to be limited, `tags` are removed prior to `extraInfo` attributes."
        )
    }

    func testGivenStatsTagsReserved_whenNumberOfAttributesExceedsLimit_itKeepsTheReservedComputeStatsTag() {
        let twiceTheLimit = AttributesSanitizer.Constraints.maxNumberOfAttributes * 2

        var mockTags = (0..<twiceTheLimit).reduce(into: [String: String]()) { tags, index in
            tags["tag-\(index)"] = .mockAny()
        }
        mockTags[SpanTags.computeStats] = "0"

        let span = SpanEvent.mockWith(tags: mockTags)

        // When
        let sanitized = SpanSanitizer(reservesStatsTags: true).sanitize(span: span)

        // Then the SDK-owned opt-out survives even though user tags were dropped to fit the limit.
        XCTAssertEqual(sanitized.tags[SpanTags.computeStats], "0", "The reserved `_dd.compute_stats` tag must never be dropped by attribute limiting")
    }

    func testGivenStatsTagsReserved_whenNumberOfAttributesExceedsLimit_itKeepsStatsEligibilityTags() {
        let twiceTheLimit = AttributesSanitizer.Constraints.maxNumberOfAttributes * 2

        var mockTags = (0..<twiceTheLimit).reduce(into: [String: String]()) { tags, index in
            tags["tag-\(index)"] = .mockAny()
        }
        mockTags[SpanTags.kind] = "client"
        mockTags[SpanTags.topLevel] = "1"
        mockTags[SpanTags.measured] = "1"

        let span = SpanEvent.mockWith(parentID: 42, tags: mockTags)

        // When
        let sanitized = SpanSanitizer(reservesStatsTags: true).sanitize(span: span)

        // Then stats eligibility tags survive even when user tags were dropped to fit the limit.
        XCTAssertEqual(sanitized.tags[SpanTags.kind], "client")
        XCTAssertEqual(sanitized.tags[SpanTags.topLevel], "1")
        XCTAssertEqual(sanitized.tags[SpanTags.measured], "1")
        XCTAssertTrue(StatsConcentrator.isEligible(SpanSnapshot(from: sanitized, startTime: .mockAny(), deployment: .mockAny(), trackingConsent: .granted, trackingConsentRevision: 0)))
    }

    func testGivenStatsTagsReserved_whenNumberOfAttributesExceedsLimit_theyAreKeptOutsideTheLimit() {
        // Given
        let span = SpanEvent.mockWith(tags: tagsExceedingTheLimitWithStatsTags())

        // When
        let sanitized = SpanSanitizer(reservesStatsTags: true).sanitize(span: span)

        // Then
        XCTAssertEqual(sanitized.tags.count, AttributesSanitizer.Constraints.maxNumberOfAttributes + statsTags.count)
        for (key, value) in statsTags {
            XCTAssertEqual(sanitized.tags[key], value)
        }
    }

    func testGivenStatsTagsNotReserved_whenNumberOfAttributesExceedsLimit_theyCountTowardsTheLimit() {
        // Given
        let span = SpanEvent.mockWith(tags: tagsExceedingTheLimitWithStatsTags())

        // When
        let sanitized = SpanSanitizer(reservesStatsTags: false).sanitize(span: span)

        // Then
        XCTAssertEqual(sanitized.tags.count, AttributesSanitizer.Constraints.maxNumberOfAttributes)
    }

    func testGivenStatsTagsNotReserved_whenNumberOfAttributesIsWithinLimit_itKeepsStatsTags() {
        // Given
        let span = SpanEvent.mockWith(tags: statsTags)

        // When
        let sanitized = SpanSanitizer(reservesStatsTags: false).sanitize(span: span)

        // Then
        XCTAssertEqual(sanitized.tags, statsTags)
    }

    // MARK: - Helpers

    private let statsTags = [
        SpanTags.computeStats: "0",
        SpanTags.kind: "client",
        SpanTags.topLevel: "1",
        SpanTags.measured: "1"
    ]

    private func tagsExceedingTheLimitWithStatsTags() -> [String: String] {
        var tags = (0..<AttributesSanitizer.Constraints.maxNumberOfAttributes).reduce(into: [String: String]()) { tags, index in
            tags["tag-\(index)"] = .mockAny()
        }
        tags.merge(statsTags) { _, statsTag in statsTag }
        return tags
    }
}
