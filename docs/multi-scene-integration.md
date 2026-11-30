# Proposed multi-scene integration

This guide is for reviewing the candidate and trying it in an app. The proposed API may change. Before merge, the candidate still needs API approval, physical iPhone Duo acceptance, final CI and maintainer approval.

## Install the complete stack

Choose a reviewed commit from the complete stack on `valpertui/s3-guarded-scene-api-delivery`. Pin that commit in Xcode or in your Swift package declaration:

```swift
.package(url: "https://github.com/DataDog/dd-sdk-ios.git",
         revision: "<COMMIT_SHA>")
```

This package requires Swift tools 6.2 or later. Add the `DatadogCore` and `DatadogRUM` package products to your app target and keep the other Datadog products your app uses. Use regular `import DatadogCore` and `import DatadogRUM` statements. The candidate uses Swift Package Manager.

## Enable tracking

Multi-scene tracking is off by default. With the flag off, keep your existing tracking calls and enabled SDK features after updating the package and imports. You can leave scene registration, view modifiers and manual context propagation out of that migration.

Automatic multi-scene tracking requires:

- iOS 27 or later.
- Boolean `true` for `UIApplicationSupportsMultipleScenes` inside `UIApplicationSceneManifest`.
- The `multiSceneTracking` feature flag set before you enable RUM.

Earlier systems and unsupported scene configurations use the existing tracking path. Your app still owns its `UIScene` lifecycle and window creation. Use your app's consent policy when initializing the SDK. The UIKit example below assumes consent has already been granted.

```swift
import DatadogCore
import DatadogRUM

func configureTelemetry(clientToken: String, applicationID: String) {
    Datadog.initialize(
        with: Datadog.Configuration(clientToken: clientToken, env: "integration"),
        trackingConsent: .granted
    )
    var configuration = RUM.Configuration(
        applicationID: applicationID,
        uiKitViewsPredicate: DefaultUIKitRUMViewsPredicate(),
        uiKitActionsPredicate: DefaultUIKitRUMActionsPredicate()
    )
    configuration.featureFlags[.multiSceneTracking] = true
    RUM.enable(with: configuration)
}
```

## Target manual work

The proposed scene overloads are available on iOS 15 and later. Invoke UI scene APIs on the main thread. Use the scene belonging to the view that owns the work:

```swift
import UIKit
import DatadogRUM

@MainActor
func trackDetail(in scene: UIWindowScene) {
    let monitor = RUMMonitor.shared()
    monitor.startView(key: "detail", name: "Detail", in: scene)
    let target = RUMViewTarget.current(in: scene)
    monitor.addAction(type: .custom, name: "Refresh", view: target)
    monitor.startResource(
        resourceKey: "detail-request",
        url: URL(string: "https://example.invalid/detail")!,
        view: target
    )
    // After the request completes, stop the Resource with the same key.
    monitor.stopResource(resourceKey: "detail-request", statusCode: 200, kind: .native)
    monitor.stopView(key: "detail", in: scene)
}
```

`RUMViewTarget.current(in:)` asks the SDK to look up that scene's tracked view when it handles each call. If a pop callback runs while Detail is still the tracked view, an action or a new Resource from the callback belongs to Detail. Once the SDK starts tracking Home, the next targeted action belongs to Home. Complete a Resource with the key used at its start, even if the scene has moved to another view. On iOS 15–26 or with the flag off, the scene overloads use existing attribution.

In Objective-C, call `[DDRUMViewTarget currentInScene:scene]` on the main thread. The factory returns `nil` off the main thread. Pass the target to a scene-aware monitor selector, including `addErrorWithMessage:stack:source:view:attributes:` for a standalone error. For Resource completion, call the existing `stopResource` or `stopResourceWithError` method with the same key you used at the start.

## Track SwiftUI navigation

The proposed `RUMNavigationHost`, `RUMNavigationDestination` and `RUMNavigationMetadata` APIs require iOS 27 or later. Guard them with `@available` or `if #available` and keep your existing view tracking on older systems. Observe the route state your app already uses for navigation.

```swift
import Combine
import SwiftUI
import DatadogRUM

enum CatalogPage: Hashable { case home, detail }

@available(iOS 27.0, *)
@MainActor
func catalogContent(current: CurrentValueSubject<CatalogPage, Never>) -> some View {
    RUMNavigationHost(
        observing: current,
        destination: { .route($0) },
        metadata: .automatic(in: "catalog")
            .overriding(CatalogPage.detail, name: "Detail", path: "/detail")
    ) {
        Text("Catalog")
    }
}
```

Keep the publisher or router alive for the navigation host's lifetime. With Swift 6.4 or later and Observation available, `RUMNavigationHost(observingCurrentDestination:metadata:in:content:)` takes a closure that returns the current `RUMNavigationDestination`. Initializing the host with only a content builder leaves existing RUM view tracking in place. Metadata supplies view names and paths while the app's router controls navigation.

## What this candidate establishes

The stack reuses accepted ownership, lifetime, fallback and transition evidence where source and dependencies still apply. Proposed-public changes expose that implementation without changing executable bodies. Normal-import Release Swift 5, Swift 6 and Objective-C consumer compilation, generated-header checks and API baseline diffs are recorded separately from runtime acceptance.

The consumer fixture is a compile/link check, not evidence of backend delivery or a completed real-app journey. Record the pinned revision, integration changes, exercised journeys and observed RUM owners during real-app integration. Those observations supplement the existing evidence.

### Known limitations

- Split view and tab bar capture limitations still apply. Collapsed and expanded layouts can produce different event counts. Check that events belong to the tracked view.
- Session Replay captured-content correctness, optional networking benchmarks and React Native Swift Package Manager integration are outside the completed qualification.
