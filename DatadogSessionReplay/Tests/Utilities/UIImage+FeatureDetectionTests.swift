/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import TestUtilities
import Testing
import UIKit

@testable import DatadogSessionReplay

@Suite(.datadogTesting)
struct UIImageFeatureDetectionTests {
    @Test("Detects text that touches the edge of a transparent image")
    func detectsTextThatTouchesTheImageEdge() throws {
        // Given
        let font = try #require(UIFont(name: "AvenirNext-Regular", size: 17))
        let text = "Tops" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
        let textSize = text.size(withAttributes: attributes)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: ceil(textSize.width), height: ceil(textSize.height)),
            format: format
        ).image { _ in
            text.draw(at: .zero, withAttributes: attributes)
        }

        // When
        let rectangles = try image.textRectangles()

        // Then
        let minX = try #require(rectangles.map(\.minX).min())
        let maxX = try #require(rectangles.map(\.maxX).max())
        #expect(minX < 1)
        #expect(maxX > image.size.width - 2)
    }
}
#endif
