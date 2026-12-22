---
last_updated: 2026-12-22
sdk_version: 3.24.0
verified_against_commit: 5f3e3a3f6
tracked_files:
  - DatadogSessionReplay/Sources/SessionReplay.swift
  - DatadogSessionReplay/Sources/SessionReplayConfiguration.swift
  - DatadogSessionReplay/Sources/SessionReplayConfiguration+RemoteConfiguration.swift
  - DatadogSessionReplay/Sources/SessionReplayPrivacyOverrides.swift
  - DatadogSessionReplay/Sources/SessionReplayPrivacyView.swift
  - DatadogSessionReplay/Sources/SessionReplayPrivacyModifiers.swift
  - DatadogInternal/Sources/Models/SessionReplay/SessionReplayConfiguration.swift
---

# Session Replay Feature

## Overview

Session Replay records and replays user sessions as video-like reproductions. It captures the visual state of the app, user interactions, and navigation. Session Replay requires RUM to be enabled first.

**Platform**: iOS, tvOS
- Recording is available only on iOS. tvOS is declared in the podspec for package compatibility only: every Session Replay source is wrapped in `#if os(iOS)`, so no recording API is compiled for tvOS.
- Session Replay is not available on macOS. The Swift package declares macOS, watchOS, and visionOS, but the module compiles no Session Replay API on those platforms.

## Quick Start Example

```swift
import SwiftUI
import DatadogCore
import DatadogRUM
import DatadogSessionReplay

// 1. Initialize Core SDK first
Datadog.initialize(
    with: Datadog.Configuration(
        clientToken: "<client_token>",
        env: "<environment>"
    ),
    trackingConsent: .granted
)

// 2. Enable RUM first (required for Session Replay)
// Session Replay requires view and action tracking to be enabled
RUM.enable(
    with: RUM.Configuration(
        applicationID: "<rum_application_id>",
        // For pure UIKit apps: UIKit predicates are enough
        uiKitViewsPredicate: DefaultUIKitRUMViewsPredicate(),
        uiKitActionsPredicate: DefaultUIKitRUMActionsPredicate(),
        // For SwiftUI or mixed apps: Both UIKit AND SwiftUI predicates needed
        swiftUIViewsPredicate: DefaultSwiftUIRUMViewsPredicate(),
        swiftUIActionsPredicate: DefaultSwiftUIRUMActionsPredicate(isLegacyDetectionEnabled: true)
    )
)

// 3. Enable Session Replay
SessionReplay.enable(
    with: SessionReplay.Configuration(
        // Sampling rate for Session Replay (applied ON TOP of RUM session sampling)
        // Example: 80% RUM × 20% SR = 16% of total sessions have replay
        // Default: 100.0
        replaySampleRate: 100.0,
        
        // Text and input masking level
        // Default: .maskAll
        // Options:
        //   .maskSensitiveInputs - Show all texts except sensitive inputs (passwords)
        //   .maskAllInputs - Mask all input fields (textfields, switches, checkboxes)
        //   .maskAll - Mask all texts and inputs (labels, etc.)
        textAndInputPrivacyLevel: .maskAll,
        
        // Image masking level
        // Default: .maskAll
        // Options:
        //   .maskNonBundledOnly - Only show bundled images (SF Symbols, UIImage(named:))
        //   .maskAll - No images recorded
        //   .maskNone - All images recorded (including downloaded/generated)
        imagePrivacyLevel: .maskAll,
        
        // Touch interaction masking
        // Default: .hide
        // Options:
        //   .show - Show all user touches
        //   .hide - Hide all user touches
        touchPrivacyLevel: .hide,
        
        // Start recording automatically when enabled
        // Default: true
        // If false, call SessionReplay.startRecording() manually
        startRecordingImmediately: true,
        
        // Custom endpoint for replay data
        // Default: nil (uses Datadog intake)
        customEndpoint: nil,
        
        // Feature flags for experimental features
        // Default: .defaults - every flag below set to false
        // Available flags:
        //   .swiftui                - Enable SwiftUI recording (experimental)
        //   .heatmaps               - Enable heatmap identifier computation (experimental)
        //   .screenChangeScheduling - DEPRECATED: now default and always enabled; setting it has no effect
        //   .compositionTreeRecording - Enable the Core Animation recording pipeline (experimental)
        featureFlags: [
            .swiftui: true,   // Enable SwiftUI recording (experimental)
            .heatmaps: false  // Enable heatmap identifier computation (experimental)
        ]
    )
)

// 4. (Optional) Manual recording control
// Use cases:
// - Start recording later if startRecordingImmediately: false
// - Stop/resume recording dynamically based on app state
SessionReplay.startRecording()
SessionReplay.stopRecording()

// 5. (Optional) Per-view privacy overrides (UIKit)
// Override privacy settings for specific UIKit views
myPasswordField.dd.sessionReplayPrivacyOverrides.textAndInputPrivacy = .maskAll
mySensitiveImage.dd.sessionReplayPrivacyOverrides.imagePrivacy = .maskAll
myInteractiveView.dd.sessionReplayPrivacyOverrides.touchPrivacy = .hide
myView.dd.sessionReplayPrivacyOverrides.hide = true  // Render as opaque wireframe

// 6. (Optional) Per-view privacy overrides (SwiftUI)
// On iOS 17 and later, use view modifiers to mask, unmask, or hide content
ProfileHeader(user: user)
    .sessionReplayMasked([.text, .images])
Text(account.planName)
    .sessionReplayUnmasked(.text)
CardDetails(card: card)
    .sessionReplayHidden()

// For other privacy levels, or on iOS 16, wrap the content in SessionReplayPrivacyView
SessionReplayPrivacyView(
    textAndInputPrivacy: .maskAll,
    imagePrivacy: .maskAll,
    touchPrivacy: .hide,
    hide: false
) {
    // Your SwiftUI content here
    Text(user.name)
    AsyncImage(url: user.avatarURL)
}
```

## Key Files

### Feature Entry Point
- **`DatadogSessionReplay/Sources/SessionReplay.swift`** - Main entry point. Call `SessionReplay.enable(with:)` to activate.
  - `startRecording()` - Start recording manually
  - `stopRecording()` - Stop recording manually

### Configuration
- **`DatadogSessionReplay/Sources/SessionReplayConfiguration.swift`** - All configuration options
  - Sampling rate, privacy levels, feature flags
- **`DatadogSessionReplay/Sources/SessionReplayConfiguration+RemoteConfiguration.swift`** - Applies Datadog Remote Configuration on top of the in-code `SessionReplay.Configuration`, once, at `SessionReplay.enable(with:)` time (see [Remote Configuration](#remote-configuration))

### Privacy Overrides (Per-View)
- **`DatadogSessionReplay/Sources/SessionReplayPrivacyOverrides.swift`** - UIKit per-view privacy control
  - Access via `view.dd.sessionReplayPrivacyOverrides`
  - Override text, image, touch privacy per view
  - Hide specific views entirely
- **`DatadogSessionReplay/Sources/SessionReplayPrivacyModifiers.swift`** - SwiftUI privacy modifiers (iOS 17+)
  - `sessionReplayMasked(_:)`, `sessionReplayUnmasked(_:)`, `sessionReplayHidden(_:)`
  - `SessionReplayContentKinds`: `.text`, `.images`, `.touches`
- **`DatadogSessionReplay/Sources/SessionReplayPrivacyView.swift`** - SwiftUI per-view privacy control (iOS 16+)
  - Use `SessionReplayPrivacyView { ... }` wrapper
  - Same privacy options as UIKit overrides

### Privacy Level Enums
- **`DatadogInternal/Sources/Models/SessionReplay/SessionReplayConfiguration.swift`** - Privacy level definitions
  - `TextAndInputPrivacyLevel`: `.maskSensitiveInputs`, `.maskAllInputs`, `.maskAll`
  - `ImagePrivacyLevel`: `.maskNonBundledOnly`, `.maskAll`, `.maskNone`
  - `TouchPrivacyLevel`: `.show`, `.hide`
  - Legacy `SessionReplayPrivacyLevel`: `.allow`, `.mask`, or `.maskUserInput` remains exported; current configuration uses the fine-grained privacy levels above
  - `SessionReplayConfiguration`: shared protocol exposing the three privacy levels to other SDK features; distinct from the customer-facing `SessionReplay.Configuration` struct

### Implementation
- **`DatadogSessionReplay/Sources/Feature/SessionReplayFeature.swift`** - Internal feature implementation
- **`DatadogSessionReplay/Sources/SessionReplayPrivacyMarker.swift`** - Internal marker behind the SwiftUI modifiers and `SessionReplayPrivacyView` on iOS 17+. It writes the overrides onto the container view that `geometryGroup()` creates for the content.
- **`DatadogSessionReplay/WebP/`** - Vendored WebP encoder (`DatadogWebP` SPM target, iOS and Mac Catalyst only; compiled into the pod on iOS) used to encode composition tree image resources

## Configuration Categories

### Sampling
- **Session Replay sampling**: `replaySampleRate` (default: 100%)
  - Applied ON TOP of RUM session sampling
  - If RUM samples 80% and SR samples 20%, only 16% of total sessions have replay

### Privacy Levels
Global privacy settings applied to all views:
- **Text/Input**: `textAndInputPrivacyLevel` (default: `.maskAll`)
- **Images**: `imagePrivacyLevel` (default: `.maskAll`)
- **Touches**: `touchPrivacyLevel` (default: `.hide`)

### Recording Control
- **Auto-start**: `startRecordingImmediately` (default: `true`)
- **Manual control**: `SessionReplay.startRecording()` / `SessionReplay.stopRecording()`
- `enable(with:in:)`, `startRecording(in:)`, and `stopRecording(in:)` accept an optional Core instance; omitting it uses the default instance.

### Per-View Privacy Overrides
Override global privacy for specific views:

**UIKit:**
```swift
view.dd.sessionReplayPrivacyOverrides.textAndInputPrivacy = .maskSensitiveInputs  // Sensitive inputs stay masked.
view.dd.sessionReplayPrivacyOverrides.imagePrivacy = .maskNone
view.dd.sessionReplayPrivacyOverrides.touchPrivacy = .show
view.dd.sessionReplayPrivacyOverrides.hide = true  // Completely hide view and subviews
```

**SwiftUI modifiers (iOS 17+):**

| Kind | `sessionReplayMasked(_:)` | `sessionReplayUnmasked(_:)` |
| --- | --- | --- |
| `.text` | `.maskAll` | `.maskSensitiveInputs` (sensitive inputs stay masked) |
| `.images` | `.maskAll` | `.maskNone` |
| `.touches` | `.hide` | `.show` |

- Kinds not in the set inherit from the enclosing view, and the innermost modifier wins.
- `sessionReplayHidden()` records a placeholder for the view and its descendants. `sessionReplayHidden(false)` adds no override.
- To toggle an override, pass an empty set or `false` instead of removing the modifier, so the view keeps its identity and state.
- Each modifier also applies `geometryGroup()`, which isolates the view's geometry from its parent.

```swift
Form {
    Section("Plan") {
        Text(account.planName)
            .sessionReplayUnmasked(.text)
    }
    Section("Billing") {
        BillingDetails(account: account)
    }
}
.sessionReplayMasked([.text, .images])
```

**SwiftUI (iOS 16+):**
Use `SessionReplayPrivacyView` on iOS 16, or for privacy levels the modifiers don't offer. It defaults to `isActive: true`. Set it to `false` to leave content unmodified. All privacy overrides, including `hide`, default to `nil` (inherit); the optional `core` parameter defaults to the default Core instance. On iOS 17+ it applies the overrides like the modifiers. On iOS 16 it hosts the content in a nested `UIHostingController`.

```swift
SessionReplayPrivacyView(
    textAndInputPrivacy: .maskSensitiveInputs,
    imagePrivacy: .maskNone,
    touchPrivacy: .show,
    hide: false
) {
    // Content to apply overrides to
}
```

## Remote Configuration

When `Datadog.Configuration.remoteConfiguration` is set, Core fetches and caches a configuration document from the Datadog CDN. If one is available (from cache or from the initial fetch) when `SessionReplay.enable(with:)` runs, it is merged onto the in-code `SessionReplay.Configuration` **once**, before the feature starts — not applied live afterward, so a later CDN refresh during the same session has no effect until the next process launch.

- The `sessionReplay` namespace overrides `replaySampleRate`, `textAndInputPrivacyLevel`, `imagePrivacyLevel`, and `touchPrivacyLevel`. `startRecordingImmediately` and `featureFlags` are not remotely configurable.
- A parameter the remote configuration omits keeps its in-code value. Passing `nil` (no remote configuration fetched) leaves the configuration unchanged.
- See `SessionReplayConfiguration+RemoteConfiguration.swift` for the merge logic.

## Common Troubleshooting Patterns

### "No Session Replay data"
1. Verify RUM is enabled first - Session Replay requires RUM
2. Check RUM view and action predicates are configured (required for Session Replay)
3. Check RUM and Session Replay sample rates are > 0
4. Remember: SR sampling is applied ON TOP of RUM sampling

### "Recording not starting"
1. Check `startRecordingImmediately` is `true`, OR
2. Call `SessionReplay.startRecording()` manually if set to `false`

### "Sensitive data visible in replay"
1. Increase privacy levels in configuration
2. Use per-view overrides for specific views: `view.dd.sessionReplayPrivacyOverrides`
3. Set `hide = true` to completely hide sensitive views, this will also hide subviews
4. In SwiftUI, use `.sessionReplayMasked(_:)` or `.sessionReplayHidden()` (iOS 17+), or `SessionReplayPrivacyView` (iOS 16)

### "Images not showing in replay"
1. Check `imagePrivacyLevel` setting
2. `.maskAll` = no images shown
3. `.maskNonBundledOnly` = only bundled images shown
4. `.maskNone` = all images shown (use with caution)

**Note on `.maskNonBundledOnly` behavior:**
- **UIKit**: Detects bundled images via `UIImage(named:)` and SF Symbols
- **SwiftUI**: Cannot detect bundled images directly, uses heuristic: images ≤ 100 points (width and height) are considered bundled

### "SwiftUI views not recorded"
1. Enable SwiftUI feature flag: `featureFlags: [.swiftui: true]`
2. Note: Session Replay SwiftUI is experimental, and some components are not supported

### "SwiftUI privacy modifier has no effect"
1. The modifiers require iOS 17. On iOS 16, use `SessionReplayPrivacyView`.
2. A modifier inside flattened content (`.drawingGroup()`, a `Canvas` symbol, or a chart annotation) has no effect. Apply it around the flattened content instead.

### Available feature flags
`FeatureFlags` is a `[FeatureFlag: Bool]` dictionary. `.defaults` has an entry for every flag, including the deprecated `.screenChangeScheduling`, all set to `false`. An omitted flag falls back to its entry in `.defaults`, or `false` if no default is declared. Every flag and its resolved value is reported in Session Replay configuration telemetry as `sr.<flag>:<value>`. Only enabled flags are reported in RUM events.

- `.swiftui` — Enable SwiftUI recording (experimental, default: `false`)
- `.heatmaps` — Enable heatmap identifier computation (experimental, default: `false`)
- `.screenChangeScheduling` — **Deprecated.** Screen change scheduling is now the default and always enabled; setting this flag has no effect. Kept on the public API for backward compatibility.
- `.compositionTreeRecording` — Enable the Core Animation recording pipeline (experimental, default: `false`)

## Feature Interactions

- **RUM**: Required - Session Replay cannot work without RUM enabled. View and action tracking must be configured.
- **WebView Tracking**: Enables Session Replay in web views. Requires:
  - `WebViewTracking.enable(webView:hosts:)` called on the native side
  - Web page instrumented with Datadog Browser SDK
  - See `DatadogWebViewTracking/Sources/WebViewTracking.swift`
- **Tracking Consent**: Respects user consent settings from Core SDK
- **Remote Configuration**: overrides `replaySampleRate` and privacy levels — see [Remote Configuration](#remote-configuration)

## Additional Context

- Session Replay recording is iOS-only; tvOS support is limited to package compatibility.
- Recording captures visual state, not actual screen pixels
- Per-view overrides inherit from parent views if not explicitly set
- `hide = true` renders view as opaque wireframe in replay and hide subviews as well
- Multiple Session Replay instances are not supported - only one can be enabled
- `SessionReplay.Configuration` also has `@_spi(Internal)` hooks for cross-platform SDKs. They are not customer API: `setAdditionalNodeRecorders(_:)` adds custom node recorders. `setCustomTextViewClasses(_:)` and `setCustomImageSemantics(_:)` (a `@MainActor (UIView) -> CustomImageSemantics?` closure; `CustomImageSemantics(hasContent:isBundled:)`) mark a cross-platform SDK's own text and image views for privacy masking in the composition tree recording pipeline (`.compositionTreeRecording`).
