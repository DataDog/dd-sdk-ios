/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import SwiftUI
import Observation
import DatadogRUM

@MainActor
struct MemoryProfilingContentView: View {
    @State private var model = MemoryProfilingModel()

    var body: some View {
        Form {
            Section(header: Text("Allocation storm")) {
                Text("Alternates Swift and Objective-C objects with 4 KiB payloads.")
                Text("Targets 51,200 allocations/sec and retains about 64 MiB. "
                    + "Replacing retained objects drives deallocations.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(model.isRunning
                     ? "Running: allocating objects and releasing replaced objects."
                     : "Stopped: allocation workload is idle.")
                Stepper("Producer threads: \(model.producerCount)", value: $model.producerCount, in: 1...8)
                    .disabled(model.isRunning)
                Button(model.isRunning ? "Stop allocation storm" : "Start allocation storm", action: model.toggle)
                    .accessibilityIdentifier("memory-allocation-storm")
            }
            Section(header: Text("Heap correlation")) {
                Text("Blocks the main thread for one second to provide an app-hang correlation for heap profiles.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Trigger app hang (1 s)", action: triggerAppHang)
                    .accessibilityIdentifier("memory-profiling-app-hang")
                    .disabled(!model.isRunning)
            }
        }
        .trackRUMView(name: "ProfilingHeavyAllocations")
        .onDisappear(perform: model.stop)
    }

    private func triggerAppHang() {
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        while ProcessInfo.processInfo.systemUptime < deadline {}
    }
}

@Observable
@MainActor
private final class MemoryProfilingModel {
    var producerCount = 1
    private(set) var isRunning = false
    @ObservationIgnored private var storm: MemoryAllocationStorm?

    func toggle() {
        guard !isRunning else {
            stop()
            return
        }
        isRunning = true
        storm = MemoryAllocationStorm(producerCount: producerCount)
        storm?.start()
    }

    func stop() {
        isRunning = false
        storm?.stop()
        storm = nil
    }
}

private final class MemoryAllocationStorm {
    private let timers: [DispatchSourceTimer]

    init(producerCount: Int) {
        timers = (0..<producerCount).map { producer in
            DispatchSource.makeTimerSource(
                queue: DispatchQueue(label: "benchmark.memory-storm.\(producer)", qos: .userInitiated)
            )
        }
    }

    func start() {
        for (producer, timer) in timers.enumerated() {
            // Each serial producer owns its ring and counters; total retention and
            // allocation rate stay fixed when the producer count changes.
            let batchSize = 256 / timers.count + (producer < 256 % timers.count ? 1 : 0)
            let capacity = 16_384 / timers.count + (producer < 16_384 % timers.count ? 1 : 0)
            var retained = [AnyObject?](repeating: nil, count: capacity)
            var count = 0
            timer.setEventHandler {
                autoreleasepool {
                    for _ in 0..<batchSize {
                        let object: AnyObject = count.isMultiple(of: 2)
                            ? MemoryStormSwiftObject(value: UInt64(count))
                            : MemoryStormObjCObject(value: UInt64(count))
                        retained[count % retained.count] = object
                        count += 1
                    }
                }
            }
            timer.schedule(deadline: .now(), repeating: .milliseconds(5))
            timer.resume()
        }
    }

    func stop() { timers.forEach { $0.cancel() } }
    deinit { timers.forEach { $0.cancel() } }
}

/// Inline bytes belong to the class instance, rather than excluded Array/Data storage.
private struct MemoryStormPayload {
    var block0: SIMD64<UInt64>
    var block1: SIMD64<UInt64>
    var block2: SIMD64<UInt64>
    var block3: SIMD64<UInt64>
    var block4: SIMD64<UInt64>
    var block5: SIMD64<UInt64>
    var block6: SIMD64<UInt64>
    var block7: SIMD64<UInt64>

    init(value: UInt64) {
        block0 = .init(repeating: value)
        block1 = block0
        block2 = block0
        block3 = block0
        block4 = block0
        block5 = block0
        block6 = block0
        block7 = block0
    }
}

private final class MemoryStormSwiftObject {
    let payload: MemoryStormPayload
    init(value: UInt64) { payload = .init(value: value) }
}

private final class MemoryStormObjCObject: NSObject {
    let payload: MemoryStormPayload
    init(value: UInt64) { payload = .init(value: value) }
}

#Preview {
    MemoryProfilingContentView()
}
