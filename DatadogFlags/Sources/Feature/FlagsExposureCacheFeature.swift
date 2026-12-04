/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Gives the exposure cache of `FlagsTracker` its own data store.
///
/// `FlagsDataStore` keys the Flags data store by client name, and any client name is valid. So a key of the exposure
/// cache in that store could replace the saved flags of a client. The core clears this data store with the others.
internal struct FlagsExposureCacheFeature: DatadogFeature {
    static let name = "flags-exposure-cache"

    let messageReceiver: any FeatureMessageReceiver = NOPFeatureMessageReceiver()
}
