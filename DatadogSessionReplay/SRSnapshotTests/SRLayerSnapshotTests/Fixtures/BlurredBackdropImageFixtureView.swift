/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import SwiftUI
import UIKit

/// A link preview card that draws its image over a blurred, clipped copy of itself.
@available(iOS 16.0, *)
internal struct BlurredBackdropImageFixtureView: View {
    private static let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { context in
        UIColor.black.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        UIColor.systemOrange.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 100, y: 50, width: 100, height: 100))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Text above the card")

            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(Color(white: 0.95))
                    .overlay {
                        Image(uiImage: Self.image)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 50)
                    }
                    .overlay {
                        Image(uiImage: Self.image)
                            .resizable()
                            .scaledToFit()
                    }
                    .frame(height: 200)
                    .clipped()

                Text("Card title")
                    .font(.headline)
                    .padding(10)
            }
            .background(Color(white: 0.95))
            .cornerRadius(10)
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.gray.opacity(0.35), lineWidth: 1)
            }

            Text("Text below the card")
        }
        .padding()
    }
}
