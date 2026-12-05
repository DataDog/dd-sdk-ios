/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DDRCWebpki

/// EXPERIMENTAL. Links the libdd-rc verify core (`DDRCWebpki.xcframework`) into the app for
/// `Flags.ResponseSigningConfiguration.verifierImplementation = .rust`. DatadogFlags finds the core at run time.
public enum DatadogFlagsRustVerifier {
    typealias Entry = @convention(c) (
        UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, Int64,
        UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, ddrc_webpki_verify_fn?, UnsafeMutableRawPointer?
    ) -> Int32

    /// The address of `ddrc_webpki_verify`. The stored reference keeps the symbol in the app binary.
    private static var entry: UnsafeRawPointer? = unsafeBitCast(ddrc_webpki_verify as Entry, to: UnsafeRawPointer?.self)

    /// Call once before the first `.rust` verification. Returns `true` when DatadogFlags can find the core.
    @discardableResult
    @inline(never)
    public static func link() -> Bool {
        guard let entry else {
            return false
        }
        // DatadogFlags looks up the same symbol with `RTLD_DEFAULT`, which is `(void *)-2` on Darwin.
        let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "ddrc_webpki_verify")
        return found == UnsafeMutableRawPointer(mutating: entry)
    }
}
