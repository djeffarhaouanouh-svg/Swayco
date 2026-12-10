import Flutter
import UIKit
import UserNotifications

/// Scene-based window setup for Flutter on iOS 13+. Instantiating the
/// FlutterViewController programmatically from `willConnectTo` and
/// attaching it to a `UIWindow(windowScene:)` is the only setup that
/// gives Flutter a properly connected UIScreen on iOS 26.x — the
/// storyboard-driven legacy path (UIMainStoryboardFile) was leaving the
/// view at 0×0 with `MediaQuery devicePixelRatio = 1.0`, even when the
/// AppDelegate fallback recreated a window manually. Confirmed via
/// Railway pings (`capture-media-query w=0.0 h=0.0`).
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene else { return }

    // A tapped push that COLD-launched the app can arrive HERE instead of
    // AppDelegate's launchOptions[.remoteNotification] — Scene-based apps
    // aren't guaranteed which path iOS uses to hand back the notification
    // that started the launch. Same UserDefaults key as the AppDelegate
    // capture, read back by NotificationClient.consumeColdLaunchIntent() on
    // the Dart side regardless of which of the two actually fired.
    if let response = connectionOptions.notificationResponse {
      persistPendingNotificationLaunchData(
        response.notification.request.content.userInfo)
    }

    let flutterVC = FlutterViewController()
    // Plugins must be registered on THIS FlutterViewController's
    // engine — registering on AppDelegate instead targets the implicit
    // engine and leaves every plugin channel disconnected from the
    // scene's Flutter UI (confirmed by Railway pings on 6.1.2+15).
    GeneratedPluginRegistrant.register(with: flutterVC)

    // STT taps WebRTC's existing mic capture through this channel instead of
    // opening a second `record` capture (which self-oscillates on iOS). Must be
    // registered AFTER GeneratedPluginRegistrant so flutter_webrtc's singleton
    // exists by the time Dart calls start.
    SwayMicTap.register(with: flutterVC.binaryMessenger)

    // Apple's native on-device STT, offered to Dart as a drop-in for the
    // Whisper recogniser. Same timing constraint as SwayMicTap: registered on
    // THIS engine's messenger, after the generated plugins.
    SwayAppleStt.register(with: flutterVC.binaryMessenger)

    // Alerts, action sheets and text prompts drawn by iOS itself.
    SwayNativeDialogs.register(with: flutterVC.binaryMessenger)

    let window = UIWindow(windowScene: windowScene)
    window.rootViewController = flutterVC
    window.makeKeyAndVisible()
    self.window = window
  }
}

/// `UIAlertController` for Dart (lib/services/native_dialogs.dart). On iOS 26
/// the system renders these in Liquid Glass. Lives in this file so the Xcode
/// project needs no new source reference.
enum SwayNativeDialogs {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "swayco/native_dialogs", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      guard let top = topController() else {
        result(nil)
        return
      }
      switch call.method {
      case "alert": presentChoices(args, style: .alert, from: top, result: result)
      case "sheet": presentChoices(args, style: .actionSheet, from: top, result: result)
      case "prompt": presentPrompt(args, from: top, result: result)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func topController() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
    while let next = top?.presentedViewController, !next.isBeingDismissed {
      top = next
    }
    return top
  }

  private static func applyTheme(_ alert: UIAlertController, _ args: [String: Any]) {
    let dark = args["dark"] as? Bool ?? true
    alert.overrideUserInterfaceStyle = dark ? .dark : .light
  }

  private static func presentChoices(
    _ args: [String: Any],
    style: UIAlertController.Style,
    from top: UIViewController,
    result: @escaping FlutterResult
  ) {
    let alert = UIAlertController(
      title: args["title"] as? String,
      message: args["message"] as? String,
      preferredStyle: style)
    applyTheme(alert, args)
    let actions = args["actions"] as? [[String: Any]] ?? []
    for (index, entry) in actions.enumerated() {
      let destructive = entry["destructive"] as? Bool ?? false
      alert.addAction(UIAlertAction(
        title: entry["label"] as? String,
        style: destructive ? .destructive : .default
      ) { _ in result(index) })
    }
    if let cancel = args["cancel"] as? String {
      alert.addAction(UIAlertAction(title: cancel, style: .cancel) { _ in result(nil) })
    }
    // An action sheet without an anchor crashes on iPad.
    // Not on iPhone: an anchored sheet loses its Cancel button on iOS 26.
    if style == .actionSheet, UIDevice.current.userInterfaceIdiom == .pad,
       let popover = alert.popoverPresentationController {
      popover.sourceView = top.view
      popover.sourceRect = CGRect(
        x: top.view.bounds.midX, y: top.view.bounds.maxY - 40, width: 1, height: 1)
      popover.permittedArrowDirections = []
    }
    top.present(alert, animated: true)
  }

  private static func presentPrompt(
    _ args: [String: Any],
    from top: UIViewController,
    result: @escaping FlutterResult
  ) {
    let alert = UIAlertController(
      title: args["title"] as? String, message: nil, preferredStyle: .alert)
    applyTheme(alert, args)
    let maxLength = args["maxLength"] as? Int ?? 60
    alert.addTextField { field in
      field.text = args["initial"] as? String
      field.autocapitalizationType = .words
      field.clearButtonMode = .whileEditing
    }
    alert.addAction(UIAlertAction(
      title: args["cancel"] as? String, style: .cancel
    ) { _ in result(nil) })
    let save = UIAlertAction(title: args["ok"] as? String, style: .default) { [weak alert] _ in
      let text = alert?.textFields?.first?.text ?? ""
      result(String(text.prefix(maxLength)))
    }
    alert.addAction(save)
    alert.preferredAction = save
    top.present(alert, animated: true)
  }
}
