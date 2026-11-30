# Proposed multi-scene candidate validation

Before merge, this stack still needs public API approval, physical iPhone Duo acceptance, final CI and maintainer approval. The proposed API can still change.

The proposed API changes access levels and Release visibility. The implementation is unchanged. The later removal of an unused prototype alias left the remaining declarations and implementation unchanged. The results below reuse earlier behavioral and consumer checks after comparing source and affected dependencies. No full SDK build or runtime run was performed after the alias removal.

| Check | Scope and result |
| --- | --- |
| Ordinary SPM Release | Existing Core and RUM products compile and link with Swift 5 and Swift 6 consumers at deployment target iOS 15. |
| External conformer | A monitor conformer using ordinary imports and all 21 target-taking Swift calls compile. The existing `OperationOptions` requirement uses a selective import from `DatadogInternal`. |
| Objective-C | Both consumer builds compile the 20 target-taking selectors. Generated Release headers contain the nullable `DDRUMViewTarget` factory. |
| Compiler configuration | Optimized products use no test-only, coverage, sanitizer, or scene-validation flags. |
| Ownership and lifecycle | Applicable accepted captures cover independent windows, delayed work, automatic and manual attribution, navigation transitions, reader lifetime, scene lifecycle and restoration. |
| Platform and fallback | Existing applicable platform, disabled-path and legacy fallback evidence is retained. Additional validation is limited to changed interfaces and unresolved delivery requirements. |

The first repository-framework Release build used test and coverage flags. Customer-build evidence comes from the **Ordinary SPM Release** check above.

Consumer compilation and linkage do not establish backend delivery or a real-app journey. The integration guide enables RUM and provides examples for that next step. Record the exact pinned revision, app integration changes, journeys and observed owners during app testing.

The integration examples passed typechecking in Swift 5 and Swift 6 language modes. With ordinary imports, the internal transition types remain unavailable to consumers. The deployment-target checks reject an unguarded iOS 27 navigation host. The snapshots generated with CI's Swift 6.2 compiler show 40 Swift additions and 22 Objective-C additions, with no removals from the pinned delivery base. The `observingCurrentDestination` initializer appears only with Swift 6.4 or later and Observation available, so it is absent from the Swift 6.2 snapshot.

The source-documentation extractor produced the RUM source inventory with diagnostics in inactive AppKit code. Its strict audit is still incomplete. The snapshots include SPI declarations and omit availability annotations. Use the ordinary-import consumer and availability checks above to see what the app can call.

### Evidence limits

- The older eight-case build-SDK and Duo matrix was never run.
- Split view and tab bar capture limitations still apply.
- Session Replay captured-content correctness, optional networking benchmarks and React Native Swift Package Manager integration are outside the completed qualification.
