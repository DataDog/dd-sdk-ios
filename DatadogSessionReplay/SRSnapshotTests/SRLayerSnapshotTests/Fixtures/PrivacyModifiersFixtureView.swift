/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Charts
import DatadogSessionReplay
import SwiftUI
import UIKit

@available(iOS 17.0, *)
internal struct PrivacyModifiersFixtureView: View {
    private static let sales = [("Mon", 3), ("Tue", 5), ("Wed", 2), ("Thu", 6), ("Fri", 4)]
    private static let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
        UIColor.systemOrange.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        UIColor.white.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 10, y: 10, width: 20, height: 20))
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Stacks") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Masked text")
                        Text("Unmasked text")
                            .sessionReplayUnmasked(.text)
                    }
                    .sessionReplayMasked(.text)

                    Text("Hidden text")
                        .sessionReplayHidden()
                }

                Section("Inputs") {
                    TextField("Placeholder", text: .constant("Masked input"))
                        .sessionReplayMasked(.text)
                    TextField("Placeholder", text: .constant("Unmasked input"))
                        .sessionReplayUnmasked(.text)
                }

                Section("Images") {
                    HStack(spacing: 16) {
                        Image(uiImage: Self.image)
                        Image(uiImage: Self.image)
                            .sessionReplayUnmasked(.images)
                    }
                    .sessionReplayMasked(.images)
                }

                Section("Chart") {
                    Chart(Self.sales, id: \.0) { sale in
                        BarMark(x: .value("Day", sale.0), y: .value("Sales", sale.1))
                    }
                    .frame(height: 120)
                    .sessionReplayMasked(.text)
                }
            }
            .navigationTitle("Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit", action: {})
                        .sessionReplayMasked(.text)
                }
            }
        }
    }
}
