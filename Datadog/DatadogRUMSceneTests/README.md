# SwiftUI scene regression tests

Run the shared `DatadogRUMSceneTests` scheme on an iOS 27 or newer simulator:

```sh
make test-ios SCHEME="DatadogRUMSceneTests" DEVICE="<SIMULATOR_NAME>"
```

The `RUMSceneTestHost` app supplies one connected scene and its delegate-owned window.
The tests install their content into that window and restore it afterward. The
standard Example app and existing SDK test targets keep their original host setup.

The suite covers view registration and lifetime, disappearance, ordinary tracked
views, committed navigation transitions, semantic navigation, observed destination
adapters, and native `NavigationStack` ownership. Tests use mock HTTP and synthetic
events. They need no client token, backend access, login, taps, or physical device.

Run the tests serially. They temporarily install main-actor testing callbacks.
The shared scheme disables parallel execution for this test bundle.

The suite defines 60 tests for Swift 6.4 or later with Observation available.
Nine of those tests, four for observed navigation and five for native navigation,
are excluded on earlier supported compilers. All tests require the iOS 27 runtime.
XCTest skips do not count as passes.

Files are divided by responsibility. Shared setup stays in
`DatadogRUMSceneTests.swift`. Helpers shared across files are internal to
the test module. JSON XCTest attachments contain synthetic observations to help
diagnose assertion failures.
