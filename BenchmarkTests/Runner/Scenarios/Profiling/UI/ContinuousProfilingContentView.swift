/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import SwiftUI
import UIKit
import DatadogRUM

@MainActor
struct ContinuousProfilingContentView: View {
    @State private var isActive = true
    @State private var isRunning = true

    var body: some View {
        Form {
            Section(header: Text("CPU and memory activity")) {
                Text("Allocates and processes 1,024 catalog objects per batch, retaining 128 between batches. "
                     + "Each batch records a catalog.refresh RUM operation, then pauses for 500 ms.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(isRunning && isActive ? "Workload: Running" : "Workload: Stopped")
                Button(isRunning ? "Stop workload" : "Start workload", action: toggleRefreshing)
                    .accessibilityIdentifier("continuous-profiling-toggle")
            }
            Section(header: Text("Main-thread signals")) {
                Button("Trigger long task (200 ms)", action: triggerLongTask)
                    .accessibilityIdentifier("continuous-profiling-long-task")
                Button("Trigger app hang (1 s)", action: triggerAppHang)
                    .accessibilityIdentifier("continuous-profiling-app-hang")
            }
        }
        .trackRUMView(name: "ContinuousProfiling")
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            isActive = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            isActive = true
        }
        .task(id: isRunning && isActive) {
            guard isRunning, isActive else {
                return
            }
            await refreshCatalog()
        }
    }

    private func toggleRefreshing() {
        isRunning.toggle()
    }

    private func triggerLongTask() {
        blockMainThread(for: 0.2)
    }

    private func triggerAppHang() {
        blockMainThread(for: 1)
    }

    private func blockMainThread(for duration: TimeInterval) {
        let deadline = ProcessInfo.processInfo.systemUptime + duration
        while ProcessInfo.processInfo.systemUptime < deadline {}
    }

    private func refreshCatalog() async {
        let monitor = RUMMonitor.shared()
        var refreshCount = 0
        while !Task.isCancelled {
            let nextRefresh = refreshCount + 1
            let operationName = "catalog.refresh"
            let operationKey = UUID().uuidString
            monitor.startOperation(
                name: operationName,
                operationKey: operationKey,
                options: ProfilingOptions(sampleRate: .maxSampleRate)
            )
            async let refreshedItems = ProfilingCatalogWorkload.makeItems(refresh: nextRefresh)
            let snapshot = await refreshedItems
            // Keep the selected objects alive through the pause without publishing UI state.
            defer { withExtendedLifetime(snapshot) {} }
            guard !Task.isCancelled else {
                monitor.failOperation(name: operationName, operationKey: operationKey, reason: .other)
                return
            }
            monitor.succeedOperation(name: operationName, operationKey: operationKey)
            refreshCount = nextRefresh

            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
        }
    }
}

/// Immutable class instances model bounded background catalog data.
private final class ProfilingCatalogItem: Sendable {
    let id: Int
    let title: String
    let category: String
    let price: Double
    let isAvailable: Bool

    init(id: Int, refresh: Int) {
        self.id = id
        title = "Product \(id + 1)"
        category = ["Books", "Home", "Outdoors", "Technology"][id % 4]
        price = Double((id * 31 + refresh * 17) % 10_000 + 100) / 100
        isAvailable = (id + refresh) % 7 != 0
    }
}

private enum ProfilingCatalogWorkload {
    static func makeItems(refresh: Int) -> [ProfilingCatalogItem] {
        var catalog: [ProfilingCatalogItem] = []
        catalog.reserveCapacity(1_024)
        for id in 0..<1_024 {
            guard !Task.isCancelled else {
                return []
            }
            catalog.append(ProfilingCatalogItem(id: id, refresh: refresh))
        }
        let available = catalog.filter(\.isAvailable).sorted {
            $0.price == $1.price ? $0.id < $1.id : $0.price < $1.price
        }
        return Array(available.prefix(128))
    }
}

#Preview {
    ContinuousProfilingContentView()
}
