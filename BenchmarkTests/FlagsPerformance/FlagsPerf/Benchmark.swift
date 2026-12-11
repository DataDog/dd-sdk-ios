/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import Combine
import DatadogCore
import DatadogFlags
import DatadogOpenFeatureProvider
import OpenFeature

/// The configuration the driver passes in the `BENCH_CONFIG` environment variable (base64 JSON).
struct BenchConfig: Decodable {
    struct Lookup: Decodable {
        var iterations: Int
        var warmup: Int?
        /// Flag key for each type: `boolean`, `string`, `integer`, `double`, `object`.
        var keys: [String: String]
    }

    struct Workflow: Decodable {
        var name: String
        var flagKey: String
        var type: String
        var targetingKey: String
        var attributes: [String: JSONValue]
        var expectedVariant: String?
        var expectedValue: JSONValue?
    }

    var runId: String
    /// `startup`, `lookup`, or `workflow`.
    var mode: String
    var clientToken: String
    var env: String
    var endpoint: String
    var exposureEndpoint: String?
    var evaluationEndpoint: String?
    var trackExposures: Bool
    var trackEvaluations: Bool?
    var targetingKey: String
    var attributes: [String: JSONValue]
    /// A flag key to read when the first flags are available, to confirm a cached value.
    var probeKey: String?
    var lookup: Lookup?
    var workflows: [Workflow]?
    var cacheWaitSeconds: Double?

    enum CodingKeys: String, CodingKey {
        case runId = "run_id", mode, clientToken = "client_token", env, endpoint
        case exposureEndpoint = "exposure_endpoint", evaluationEndpoint = "evaluation_endpoint"
        case trackExposures = "track_exposures", trackEvaluations = "track_evaluations"
        case targetingKey = "targeting_key", attributes, probeKey = "probe_key"
        case lookup, workflows, cacheWaitSeconds = "cache_wait_seconds"
    }
}

extension BenchConfig.Workflow {
    enum CodingKeys: String, CodingKey {
        case name, flagKey = "flag_key", type, targetingKey = "targeting_key", attributes
        case expectedVariant = "expected_variant", expectedValue = "expected_value"
    }
}

/// A JSON value for configuration input and result output.
indirect enum JSONValue: Codable, Equatable {
    case string(String), int(Int64), double(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    var openFeatureValue: Value {
        switch self {
        case .string(let v): return .string(v)
        case .int(let v): return .integer(v)
        case .double(let v): return .double(v)
        case .bool(let v): return .boolean(v)
        case .array(let v): return .list(v.map { $0.openFeatureValue })
        case .object(let v): return .structure(v.mapValues { $0.openFeatureValue })
        case .null: return .null
        }
    }

    init(_ value: Value) {
        switch value {
        case .string(let v): self = .string(v)
        case .integer(let v): self = .int(v)
        case .double(let v): self = .double(v)
        case .boolean(let v): self = .bool(v)
        case .list(let v): self = .array(v.map(JSONValue.init))
        case .structure(let v): self = .object(v.mapValues(JSONValue.init))
        case .date(let v): self = .string(ISO8601DateFormatter().string(from: v))
        case .null: self = .null
        }
    }
}

/// Collects named time marks relative to the start of the run.
final class Marks: @unchecked Sendable {
    let originNs: UInt64
    let originWall: Date
    private let lock = NSLock()
    private(set) var values: [String: Double] = [:]
    private(set) var events: [[String: JSONValue]] = []

    init() {
        originWall = Date()
        originNs = nowNs()
    }

    func ms(_ t: UInt64) -> Double { Double(Int64(t) - Int64(originNs)) / 1_000_000 }

    /// Records the first time only.
    func mark(_ name: String, at t: UInt64 = nowNs()) {
        lock.lock(); defer { lock.unlock() }
        if values[name] == nil { values[name] = ms(t) }
    }

    func event(_ name: String, _ extra: [String: JSONValue] = [:], at t: UInt64 = nowNs()) {
        lock.lock(); defer { lock.unlock() }
        var e = extra
        e["name"] = .string(name)
        e["t_ms"] = .double(ms(t))
        events.append(e)
    }
}

private final class StateRecorder: FlagsStateListener {
    let marks: Marks
    init(marks: Marks) { self.marks = marks }
    func flagsStateDidChange(_ newState: FlagsClientState) {
        let name = "\(newState)"
        marks.event("client_state", ["state": .string(name)])
        marks.mark("client_state_\(name)")
    }
}

@MainActor
enum Benchmark {
    static func emit(_ output: [String: JSONValue]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(JSONValue.object(output))) ?? Data("{}".utf8)
        FileHandle.standardOutput.write(Data("BENCH_RESULT ".utf8) + data + Data("\n".utf8))
    }

    static func runFromEnvironment() async -> [String: JSONValue] {
        guard let encoded = ProcessInfo.processInfo.environment["BENCH_CONFIG"],
              let data = Data(base64Encoded: encoded) else {
            return ["error": .string("missing BENCH_CONFIG")]
        }
        do {
            let config = try JSONDecoder().decode(BenchConfig.self, from: data)
            return await run(config)
        } catch {
            return ["error": .string("invalid BENCH_CONFIG: \(error)")]
        }
    }

    static func context(_ targetingKey: String, _ attributes: [String: JSONValue]) -> EvaluationContext {
        MutableContext(
            targetingKey: targetingKey,
            structure: MutableStructure(attributes: attributes.mapValues { $0.openFeatureValue })
        )
    }

    static func run(_ config: BenchConfig) async -> [String: JSONValue] {
        var output: [String: JSONValue] = ["run_id": .string(config.runId), "mode": .string(config.mode)]
        let marks = Marks()
        let recorder = StateRecorder(marks: marks)
        var cancellables = Set<AnyCancellable>()

        // 1. Core SDK. It is not part of time to ready, but its cost is recorded.
        marks.mark("core_init_start")
        Datadog.initialize(
            with: Datadog.Configuration(clientToken: config.clientToken, env: config.env, site: .us1, service: "ffe-perf-ios"),
            trackingConsent: .granted
        )
        marks.mark("core_init_done")

        // 2. Time to ready starts here.
        var flagsConfig = Flags.Configuration(
            customFlagsEndpoint: URL(string: config.endpoint),
            customExposureEndpoint: config.exposureEndpoint.flatMap(URL.init(string:)),
            trackExposures: config.trackExposures,
            customEvaluationEndpoint: config.evaluationEndpoint.flatMap(URL.init(string:)),
            rumIntegrationEnabled: false
        )
        flagsConfig.trackEvaluations = config.trackEvaluations ?? true
        marks.mark("init_start")
        Flags.enable(with: flagsConfig)
        marks.mark("flags_enable_done")
        let provider = DatadogProvider()
        marks.mark("provider_created")

        let flagsClient = FlagsClient.shared()
        flagsClient.state.addListener(recorder)
        let firstFlags = flagsClient.onFirstFlags { event in
            let t = nowNs()
            marks.mark("first_flags", at: t)
            var extra: [String: JSONValue] = ["flags_changed": .int(Int64(event.flagsChanged.count))]
            if let key = config.probeKey {
                let details = flagsClient.getDetails(key: key, defaultValue: "__default__")
                marks.mark("first_value")
                extra["probe_value"] = .string(details.value)
                extra["probe_variant"] = details.variant.map(JSONValue.string) ?? .null
                extra["probe_reason"] = details.reason.map(JSONValue.string) ?? .null
                extra["probe_error"] = details.error.map { .string("\($0)") } ?? .null
            }
            marks.event("first_flags", extra, at: t)
        }

        OpenFeatureAPI.shared.observe()
            .sink { event in
                guard let event else { return }
                let t = nowNs()
                marks.event("provider_event", ["event": .string("\(event)")], at: t)
                if case .ready = event { marks.mark("ready_event", at: t) }
            }
            .store(in: &cancellables)

        marks.mark("set_provider_start")
        await OpenFeatureAPI.shared.setProviderAndWait(
            provider: provider,
            initialContext: context(config.targetingKey, config.attributes)
        )
        marks.mark("provider_initialized")
        output["provider_status"] = .string("\(OpenFeatureAPI.shared.getProviderStatus())")
        output["client_state"] = .string("\(flagsClient.state.currentState)")

        // 3. Cache write. The SDK writes the file after it installs the response.
        await waitForCacheWrite(marks: marks, timeout: config.cacheWaitSeconds ?? 5)

        if config.mode == "lookup", let lookup = config.lookup {
            output["lookup"] = .object(runLookups(lookup))
        }
        if config.mode == "workflow", let workflows = config.workflows {
            var results: [JSONValue] = []
            for workflow in workflows {
                results.append(.object(await runWorkflow(workflow, iterations: config.lookup?.iterations ?? 100_000, warmup: config.lookup?.warmup ?? 1_000)))
            }
            output["workflows"] = .array(results)
        }

        firstFlags.cancel()
        output["marks_ms"] = .object(marks.values.mapValues(JSONValue.double))
        output["events"] = .array(marks.events.map(JSONValue.object))
        output["network"] = .array(NetworkProbe.shared.snapshot().map { exchange in
            var e: [String: JSONValue] = [
                "request_sent_ms": .double(marks.ms(exchange.requestSentNs)),
                "headers": .object(exchange.headers.mapValues(JSONValue.string))
            ]
            e["response_received_ms"] = exchange.responseReceivedNs.map { .double(marks.ms($0)) } ?? .null
            e["status"] = exchange.statusCode.map { .int(Int64($0)) } ?? .null
            e["body_bytes"] = exchange.bodyBytes.map { .int(Int64($0)) } ?? .null
            e["error"] = exchange.error.map(JSONValue.string) ?? .null
            return .object(e)
        })
        return output
    }

    /// Waits until the flags cache file has a modification time after the run start.
    /// The modification time gives the write time, so the poll interval does not change the result.
    static func waitForCacheWrite(marks: Marks, timeout: Double) async {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.datadoghq/v2")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let mtime = latestFlagsCacheWrite(under: caches), mtime > marks.originWall {
                let ms = mtime.timeIntervalSince(marks.originWall) * 1_000
                marks.event("cache_written", ["t_from_wall_ms": .double(ms)])
                // Store the wall-clock offset as the mark.
                marks.recordWallMark("cache_written", ms: ms)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        marks.event("cache_write_not_seen")
    }

    static func latestFlagsCacheWrite(under root: URL) -> Date? {
        guard let instances = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        var latest: Date?
        for instance in instances {
            let file = instance.appendingPathComponent("1/flags/\(FlagsClient.defaultName)")
            if let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date {
                latest = max(latest ?? date, date)
            }
        }
        return latest
    }

    // MARK: - Lookups

    static func runLookups(_ lookup: BenchConfig.Lookup) -> [String: JSONValue] {
        let client = OpenFeatureAPI.shared.getClient()
        var result: [String: JSONValue] = ["clock_overhead": .object(clockOverhead())]
        let n = lookup.iterations, warm = lookup.warmup ?? 1_000
        for (type, key) in lookup.keys.sorted(by: { $0.key < $1.key }) {
            var sample: [String: JSONValue] = ["flag_key": .string(key)]
            let stats: [String: JSONValue]
            switch type {
            case "boolean":
                let d = client.getBooleanDetails(key: key, defaultValue: false)
                sample.merge(describe(d.value.description, d.variant, d.reason, d.errorCode)) { $1 }
                stats = measure(n, warm) { _ = client.getBooleanDetails(key: key, defaultValue: false) }
            case "string":
                let d = client.getStringDetails(key: key, defaultValue: "")
                sample.merge(describe(d.value, d.variant, d.reason, d.errorCode)) { $1 }
                stats = measure(n, warm) { _ = client.getStringDetails(key: key, defaultValue: "") }
            case "integer":
                let d = client.getIntegerDetails(key: key, defaultValue: 0)
                sample.merge(describe(d.value.description, d.variant, d.reason, d.errorCode)) { $1 }
                stats = measure(n, warm) { _ = client.getIntegerDetails(key: key, defaultValue: 0) }
            case "double":
                let d = client.getDoubleDetails(key: key, defaultValue: 0)
                sample.merge(describe(d.value.description, d.variant, d.reason, d.errorCode)) { $1 }
                stats = measure(n, warm) { _ = client.getDoubleDetails(key: key, defaultValue: 0) }
            case "object":
                let d = client.getObjectDetails(key: key, defaultValue: .null)
                sample.merge(describe(d.value.description, d.variant, d.reason, d.errorCode)) { $1 }
                stats = measure(n, warm) { _ = client.getObjectDetails(key: key, defaultValue: .null) }
            default:
                continue
            }
            sample["stats"] = .object(stats)
            result[type] = .object(sample)
        }
        return result
    }

    static func describe(_ value: String, _ variant: String?, _ reason: String?, _ error: ErrorCode?) -> [String: JSONValue] {
        [
            "value": .string(String(value.prefix(200))),
            "variant": variant.map(JSONValue.string) ?? .null,
            "reason": reason.map(JSONValue.string) ?? .null,
            "error_code": error.map { .string("\($0)") } ?? .null
        ]
    }

    /// Times each call on its own and returns percentiles in nanoseconds.
    static func measure(_ iterations: Int, _ warmup: Int, _ body: () -> Void) -> [String: JSONValue] {
        for _ in 0..<warmup { body() }
        var samples = [UInt64](repeating: 0, count: iterations)
        let start = nowNs()
        for i in 0..<iterations {
            let t0 = nowNs()
            body()
            samples[i] = nowNs() &- t0
        }
        let total = nowNs() &- start
        return summarize(samples, totalNs: total)
    }

    static func summarize(_ input: [UInt64], totalNs: UInt64) -> [String: JSONValue] {
        let s = input.sorted()
        func p(_ q: Double) -> JSONValue { .int(Int64(s[min(s.count - 1, Int((q * Double(s.count)).rounded(.up)) - 1)])) }
        let sum = s.reduce(0, +)
        return [
            "unit": .string("ns"), "n": .int(Int64(s.count)),
            "min": .int(Int64(s.first ?? 0)), "p50": p(0.50), "p90": p(0.90), "p99": p(0.99), "p999": p(0.999),
            "max": .int(Int64(s.last ?? 0)), "mean": .double(Double(sum) / Double(max(1, s.count))),
            "loop_total_ns": .int(Int64(totalNs))
        ]
    }

    /// The cost of the two clock reads around each sample.
    static func clockOverhead() -> [String: JSONValue] {
        measure(100_000, 1_000) {}
    }

    // MARK: - Workflows

    static func runWorkflow(_ workflow: BenchConfig.Workflow, iterations: Int, warmup: Int) async -> [String: JSONValue] {
        var result: [String: JSONValue] = ["name": .string(workflow.name), "flag_key": .string(workflow.flagKey)]
        let client = OpenFeatureAPI.shared.getClient()
        let t0 = nowNs()
        await OpenFeatureAPI.shared.setEvaluationContextAndWait(
            evaluationContext: context(workflow.targetingKey, workflow.attributes)
        )
        result["context_switch_ms"] = .double(Double(nowNs() - t0) / 1_000_000)

        let observed: JSONValue
        let variant: String?
        let stats: [String: JSONValue]
        switch workflow.type {
        case "boolean":
            let d = client.getBooleanDetails(key: workflow.flagKey, defaultValue: false)
            observed = .bool(d.value); variant = d.variant
            result.merge(describe(d.value.description, d.variant, d.reason, d.errorCode)) { $1 }
            stats = measure(iterations, warmup) { _ = client.getBooleanDetails(key: workflow.flagKey, defaultValue: false) }
        case "integer":
            let d = client.getIntegerDetails(key: workflow.flagKey, defaultValue: 0)
            observed = .int(d.value); variant = d.variant
            result.merge(describe(d.value.description, d.variant, d.reason, d.errorCode)) { $1 }
            stats = measure(iterations, warmup) { _ = client.getIntegerDetails(key: workflow.flagKey, defaultValue: 0) }
        case "double":
            let d = client.getDoubleDetails(key: workflow.flagKey, defaultValue: 0)
            observed = .double(d.value); variant = d.variant
            result.merge(describe(d.value.description, d.variant, d.reason, d.errorCode)) { $1 }
            stats = measure(iterations, warmup) { _ = client.getDoubleDetails(key: workflow.flagKey, defaultValue: 0) }
        case "object", "json":
            let d = client.getObjectDetails(key: workflow.flagKey, defaultValue: .null)
            observed = JSONValue(d.value); variant = d.variant
            result.merge(describe(d.value.description, d.variant, d.reason, d.errorCode)) { $1 }
            stats = measure(iterations, warmup) { _ = client.getObjectDetails(key: workflow.flagKey, defaultValue: .null) }
        default:
            let d = client.getStringDetails(key: workflow.flagKey, defaultValue: "__default__")
            observed = .string(d.value); variant = d.variant
            result.merge(describe(d.value, d.variant, d.reason, d.errorCode)) { $1 }
            stats = measure(iterations, warmup) { _ = client.getStringDetails(key: workflow.flagKey, defaultValue: "__default__") }
        }
        var correct = true
        if let expected = workflow.expectedVariant { correct = correct && variant == expected }
        if let expected = workflow.expectedValue { correct = correct && observed == expected }
        result["correct"] = .bool(correct)
        result["expected_variant"] = workflow.expectedVariant.map(JSONValue.string) ?? .null
        result["expected_value"] = workflow.expectedValue ?? .null
        result["stats"] = .object(stats)
        return result
    }
}

extension Marks {
    func recordWallMark(_ name: String, ms: Double) {
        mark(name, at: originNs &+ UInt64(max(0, ms) * 1_000_000))
    }
}
