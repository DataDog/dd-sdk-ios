/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import UIKit

import DatadogInternal
import DatadogCore
import DatadogBenchmarks

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let applicationInfo = try! AppInfo() // crash if info are missing or malformed
    private var vitals: Vitals?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else {
            return
        }

        // serve the Rick & Morty API from bundled data so runs don't depend on the public API
        RickMortyMockURLProtocol.register()

        window = UIWindow(windowScene: windowScene)
        window?.rootViewController = UIViewController()

        if !open(connectionOptions.urlContexts), let scenario = SyntheticScenario() {
            start(scenario: scenario, run: SyntheticRun())
        }

        window?.makeKeyAndVisible()
    }

    func scene(_ scene: UIScene, openURLContexts urlContexts: Set<UIOpenURLContext>) {
        _ = open(urlContexts)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        stop()
    }

    private func open(_ contexts: Set<UIOpenURLContext>) -> Bool {
        var handled = false
        for context in contexts {
            if open(context.url) {
                handled = true
            }
        }
        return handled
    }

    private func open(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "bench" else {
            return false
        }

        // bench://stop
        if components.host == "stop" {
            stop()
            return true
        }

        // bench://start?scenario=<scenario>&run=<run>
        if components.host == "start",
           let scenario = SyntheticScenario(urlComponents: components),
           let run = SyntheticRun(urlComponents: components) {
            start(scenario: scenario, run: run)
            return true
        }

        return false
    }

    /// Starts instruments for the given run and scenario.
    ///
    /// - Parameters:
    ///   - scenario: The benchmark scenario.
    ///   - run: The benchmark run.
    private func start(
        scenario: SyntheticScenario,
        run: SyntheticRun
    ) {
        stop()

        switch run {
        case .baseline, .instrumented:
            collectApplicationVitals(scenario: scenario, run: run)
        case .profiling:
            profileSDK(scenario: scenario, run: run)
        case .none:
            break
        }

        if run == .baseline {
            // only instrument the Features shared with
            // the instrumented run
            scenario.instrumentBaseline(with: applicationInfo)
        } else {
            // instrument the application with Datadog SDK
            // when not in baseline run
            scenario.instrument(with: applicationInfo)
        }

        window?.rootViewController = scenario.initialViewController
    }

    /// Stops all current instruments.
    ///
    /// The same process can run multiple scenarios and instruments when receiving a deeplink.
    /// It is important to stop current instruments before starting a new run.
    private func stop() {
        // Remove the workload before shutting down its instrumentation.
        window?.rootViewController = UIViewController()
        vitals = nil
        Datadog.stopInstance()
#if DD_BENCHMARK
        DatadogInternal.bench = (NOPBench(), NOPBench())
#endif
    }

    /// Starts collection vitals of the runner application.
    ///
    /// - Parameters:
    ///   - scenario: The benchmark scenario.
    ///   - run: The benchmark run.
    private func collectApplicationVitals(
        scenario: SyntheticScenario,
        run: SyntheticRun
    ) {
        let vitals = Vitals(
            provider: Benchmarks.meterProvider(
                with: Benchmarks.Configuration(
                    info: applicationInfo,
                    scenario: scenario,
                    run: run
                )
            )
        )

        vitals.observeCPU()
        vitals.observeMemory()
        vitals.observeFPS()

        self.vitals = vitals // Keep vitals in memory
    }

    /// Starts profiling the SDK while running the application.
    ///
    /// - Parameters:
    ///   - scenario: The benchmark scenario.
    ///   - run: The benchmark run.
    private func profileSDK(
        scenario: SyntheticScenario,
        run: SyntheticRun
    ) {
        // Collect traces during profiling run
        let profiler = Profiler(
            provider: Benchmarks.tracerProvider(
                with: Benchmarks.Configuration(
                    info: applicationInfo,
                    scenario: scenario,
                    run: run
                )
            )
        )

        let meter = Meter(
            provider: Benchmarks.meterProvider(
                with: Benchmarks.Configuration(
                    info: applicationInfo,
                    scenario: scenario,
                    run: run
                )
            )
        )
#if DD_BENCHMARK
        DatadogInternal.bench = (profiler, meter) // Inject profiler and meter to collect telemetry
#endif
    }
}
