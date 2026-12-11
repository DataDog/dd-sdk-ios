/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import SwiftUI

/// A stack with a shadow, scrolled so that its top is offscreen.
///
/// SwiftUI hosts the horizontal scroll view in a wrapper placed at the top of the stack.
/// The wrapper is offscreen and doesn't clip, while the scroll view inside it is visible.
@available(iOS 16.0, *)
internal struct ScrolledEffectGroupFixtureView: View {
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    Color.blue
                        .frame(height: 1_000)

                    ScrollView(.horizontal) {
                        HStack(spacing: 16) {
                            ForEach(0..<3) { _ in
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(.orange)
                                    .frame(width: 160, height: 200)
                            }
                        }
                        .padding(.horizontal)
                    }

                    Color.green
                        .frame(height: 80)
                        .id("bottom")
                }
                .shadow(radius: 4)
            }
            .onAppear {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }
}
