# Shared rules decoding vectors

`ufc-protobuf-decoding/decoding-vectors.json` is copied unchanged from [DataDog/ffe-system-test-data](https://github.com/DataDog/ffe-system-test-data) at commit `c40dad7e495ea2ccb164b96bbc100b7104f18a7d`. Do not edit it. To update it, copy the same path from a newer commit and update the commit here.

Each vector gives protobuf bytes and whether a decoder of `ufc.proto` must accept or reject them. The expected outcomes are those of SwiftProtobuf 1.41.0. `RulesConfigurationDecoderTests.testAcceptsAndRejectsTheSameBytesAsSwiftProtobuf` checks them with `RulesConfigurationDecoder`, and the Android SDK checks the same vectors.
