/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import DatadogInternal

internal final class ProfilingContextMessageReceiver: FeatureMessageReceiver {
    let profilingSamplerProvider: ProfilingSamplerProvider

    init(profilingSamplerProvider: ProfilingSamplerProvider) {
        self.profilingSamplerProvider = profilingSamplerProvider
    }

    func receive(message: FeatureMessage, from core: DatadogCoreProtocol) -> Bool {
        guard case let .context(context) = message else {
            return false
        }

        let deterministicSampler = context.additionalContext(ofType: RUMCoreContext.self)?.sessionSampler
        if let deterministicSampler {
            profilingSamplerProvider.updateWith(deterministicSampler: deterministicSampler)
        }
        let isMemorySampled = context.trackingConsent == .granted
            && profilingSamplerProvider.memory.sampled(for: deterministicSampler) == true
        if context.additionalContext(ofType: MemoryProfilingContext.self)?.isSampled != isMemorySampled {
            core.set(context: { MemoryProfilingContext(isSampled: isMemorySampled) })
        }

        return false
    }
}
