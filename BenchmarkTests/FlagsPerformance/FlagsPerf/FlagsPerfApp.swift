/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import SwiftUI
import UIKit

/// Benchmark host app. It runs one measurement per launch, prints one `BENCH_RESULT` line, and exits.
@main
struct FlagsPerfApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            Text("FlagsPerf")
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        NetworkProbe.install()
        Task { @MainActor in
            let output = await Benchmark.runFromEnvironment()
            Benchmark.emit(output)
            exit(0)
        }
        return true
    }
}
