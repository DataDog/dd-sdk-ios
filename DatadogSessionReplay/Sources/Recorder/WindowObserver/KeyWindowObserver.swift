/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import Foundation
import UIKit

/// Finds the relevant window(s) in current application.
/// Ref.: https://developer.apple.com/documentation/uikit/uiwindow/1621612-iskeywindow
///
/// It is meant to hide the complexity of windows and scenes management among different versions of iOS.
internal class KeyWindowObserver: AppWindowObserver {
    private static let ignoredWindowClassNames: Set<String> = [
        "UITextEffectsWindow",
        "UIRemoteKeyboardWindow",
        "_UIKeyboardWindow"
    ]

    /// Returns the key window of the app.
    var relevantWindow: UIWindow? {
        return findONiOS13AndLater()
    }

    /// Returns all visible application windows in the active scene, ordered back-to-front by `windowLevel`.
    var relevantWindows: [UIWindow] {
        guard let scene = activeWindowScene() else {
            return relevantWindow.map { [$0] } ?? []
        }
        return Self.relevantWindows(from: scene.windows)
    }

    internal static func relevantWindows(from windows: [UIWindow]) -> [UIWindow] {
        return windows
            .filter { window in
                !window.isHidden &&
                window.alpha > 0 &&
                !window.bounds.isEmpty &&
                !ignoredWindowClassNames.contains(NSStringFromClass(type(of: window)))
            }
            .sorted { $0.windowLevel < $1.windowLevel }
    }

    private func findONiOS13AndLater() -> UIWindow? {
        return UIApplication.managedShared?
            .connectedScenes
            .flatMap { ($0 as? UIWindowScene)?.windows ?? [] }
            .first { $0.isKeyWindow }
    }

    private func activeWindowScene() -> UIWindowScene? {
        let windowScenes = UIApplication.managedShared?
            .connectedScenes
            .compactMap { $0 as? UIWindowScene } ?? []

        if let keyScene = windowScenes.first(where: { $0.windows.contains(where: \.isKeyWindow) }) {
            return keyScene
        }
        return windowScenes.first(where: { $0.activationState == .foregroundActive })
    }
}

private extension UIApplication {
    /// `UIApplication.shared` does not compile in some environments (e.g. notification service app extension), resulting with:
    /// _"shared' is unavailable in application extensions for iOS: Use view controller based solutions where appropriate instead"_.
    ///
    /// As a workaround, this `managedShared` utility provides a key-path access to the `UIApplication.shared` to make the compiler pass.
    static var managedShared: UIApplication? {
        return UIApplication
            .value(forKeyPath: #keyPath(UIApplication.shared)) as? UIApplication // swiftlint:disable:this unsafe_uiapplication_shared
    }
}
#endif
