/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import Foundation
import CoreGraphics

internal extension CGRect {
    /// Whether every edge of this rect is a finite value. `false` for `CGRect.infinite` and `CGRect.null`.
    var isFinite: Bool {
        !isInfinite && minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite
    }

    enum HorizontalAlignment {
        case left, right, center
    }

    enum VerticalAlignment {
        case top, bottom, middle
    }

    /// Puts this rect inside other rect with given alignment.
    func putInside(
        _ other: CGRect,
        horizontalAlignment: HorizontalAlignment,
        verticalAlignment: VerticalAlignment
    ) -> CGRect {
        var new = self

        switch horizontalAlignment {
        case .left:     new.origin.x = other.minX
        case .right:    new.origin.x = other.maxX - new.size.width
        case .center:   new.origin.x = other.minX + (other.size.width - new.size.width) * 0.5
        }

        switch verticalAlignment {
        case .top:      new.origin.y = other.minY
        case .bottom:   new.origin.y = other.maxY - new.size.height
        case .middle:   new.origin.y = other.minY + (other.size.height - new.size.height) * 0.5
        }

        return new
    }

    /// The approximate font size at which `text` fills this rect, computed as √(area / number of characters).
    ///
    /// Returns `nil` for empty text, or when this rect's geometry does not produce a representable size,
    /// such as a non-finite frame.
    func fittingFontSize(for text: String) -> Int64? {
        guard !text.isEmpty else {
            return nil
        }

        let size = (width * height / CGFloat(text.count)).squareRoot()
        return Int64(exactly: size.rounded(.down))
    }
}
#endif
