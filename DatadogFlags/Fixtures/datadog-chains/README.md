# Datadog edge chains

The certificate chains that the staging edge and the 7 production edges serve: the leaf, then the DC intermediate A1
and S1. Each chain ends at the Remote Config root R1. These files hold public certificates only.

They are copies of `packages/browser/test/transport/responseSigning/chain/*-chain.json` in DataDog/openfeature-js-client
`main` (commit `8e88a950`). `FlagsSigningChainVerifierTests.testEachDatadogChainVerifiesOnlyForItsOwnEndpoint` reads them.
