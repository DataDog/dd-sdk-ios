/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import SwiftUI

import DatadogCore
import DatadogRUM
import DatadogProfiling

struct ProfilingScenario: Scenario {
    enum Workload: String {
        case continuous = "ContinuousProfiling"
        case cpu = "ProfilingCPU"
        case heavyAllocations = "ProfilingHeavyAllocations"
    }

    private let workload: Workload

    init(workload: Workload) {
        self.workload = workload
    }

    var initialViewController: UIViewController {
        switch workload {
        case .continuous:
            return UIHostingController(rootView: ContinuousProfilingContentView())
        case .cpu:
            return UIHostingController(rootView: ProfilingContentView())
        case .heavyAllocations:
            return UIHostingController(rootView: MemoryProfilingContentView())
        }
    }

    func instrument(with info: AppInfo) {
        let configuration: Profiling.Configuration
        switch workload {
        case .continuous:
            configuration = .init(applicationLaunchSampleRate: .zero, cpuSampleRate: .maxSampleRate, memorySampleRate: .maxSampleRate)
        case .cpu:
            configuration = .init(applicationLaunchSampleRate: .zero, cpuSampleRate: .maxSampleRate, memorySampleRate: .zero)
        case .heavyAllocations:
            configuration = .init(applicationLaunchSampleRate: .zero, cpuSampleRate: .zero, memorySampleRate: .maxSampleRate)
        }

        Datadog.initialize(
            with: .benchmark(info: info),
            trackingConsent: .granted
        )

        RUM.enable(
            with: RUM.Configuration(
                applicationID: info.applicationID,
                longTaskThreshold: 0.1,
                appHangThreshold: 0.4,
                // Heavy-allocation workloads create synthetic outliers in profiler diagnostics.
                // Keep benchmark telemetry out of SDK health dashboards.
                telemetrySampleRate: 0
            )
        )

        RUMMonitor.shared().addAttribute(forKey: "scenario", value: workload.rawValue)
        Profiling.enable(with: configuration)
    }
}
