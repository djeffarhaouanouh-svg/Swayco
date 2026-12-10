import Flutter
import SwiftUI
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
      case "sheet":
        if #available(iOS 26.0, *) {
          presentMenu(args, from: top, result: result)
        } else {
          presentChoices(args, style: .actionSheet, from: top, result: result)
        }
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

  /// The Apple-style glass menu with icons, opened next to the touch. UIKit
  /// only opens a real `UIMenu` from a native button, and these menus also come
  /// from long presses on Flutter rows.
  @available(iOS 26.0, *)
  private static func presentMenu(
    _ args: [String: Any],
    from top: UIViewController,
    result: @escaping FlutterResult
  ) {
    let items = (args["actions"] as? [[String: Any]] ?? []).enumerated().map { index, entry in
      SwayMenuItem(
        id: index,
        label: entry["label"] as? String ?? "",
        symbol: entry["icon"] as? String,
        destructive: entry["destructive"] as? Bool ?? false)
    }
    let size = top.view.bounds.size
    let anchor = CGPoint(
      x: (args["x"] as? Double).map { CGFloat($0) } ?? size.width / 2,
      y: (args["y"] as? Double).map { CGFloat($0) } ?? size.height - 80)
    var answered = false
    weak var host: UIViewController?
    let view = SwayMenuView(
      title: args["title"] as? String, items: items, anchor: anchor
    ) { picked in
      if answered { return }
      answered = true
      // Answer once the menu is gone, so a photo picker can open right after.
      host?.dismiss(animated: false) { result(picked) }
    }
    let controller = UIHostingController(rootView: view)
    controller.modalPresentationStyle = .overFullScreen
    controller.view.backgroundColor = .clear
    controller.overrideUserInterfaceStyle =
      (args["dark"] as? Bool ?? true) ? .dark : .light
    host = controller
    top.present(controller, animated: false)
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

struct SwayMenuItem: Identifiable {
  let id: Int
  let label: String
  let symbol: String?
  let destructive: Bool
}

@available(iOS 26.0, *)
struct SwayMenuView: View {
  let title: String?
  let items: [SwayMenuItem]
  let anchor: CGPoint
  let onPick: (Int?) -> Void

  @State private var shown = false
  private let width: CGFloat = 260

  var body: some View {
    GeometryReader { geo in
      let size = geo.size
      // Under the finger in the top half of the screen, above it otherwise.
      let below = anchor.y < size.height / 2
      let left = min(max(anchor.x - width / 2, 12), size.width - width - 12)
      let touch = min(max(anchor.y, 60), size.height - 60)
      ZStack(alignment: below ? .topLeading : .bottomLeading) {
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture { onPick(nil) }
        panel
          .scaleEffect(
            shown ? 1 : 0.6,
            anchor: UnitPoint(x: (anchor.x - left) / width, y: below ? 0 : 1))
          .opacity(shown ? 1 : 0)
          .padding(.leading, left)
          .padding(
            below ? .top : .bottom,
            below ? touch + 12 : size.height - touch + 12)
      }
      .frame(width: size.width, height: size.height)
    }
    .ignoresSafeArea()
    .onAppear {
      withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { shown = true }
    }
  }

  private var panel: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let title, !title.isEmpty {
        Text(title)
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 20)
          .padding(.vertical, 8)
      }
      ForEach(items) { item in
        // A line between the harmless entries and the red ones.
        if item.destructive, item.id > 0, !items[item.id - 1].destructive {
          Divider().padding(.horizontal, 20).padding(.vertical, 6)
        }
        Button {
          onPick(item.id)
        } label: {
          HStack(spacing: 14) {
            if let symbol = item.symbol {
              Image(systemName: symbol).frame(width: 28)
            }
            Text(item.label)
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
          }
          .font(.body)
          .foregroundStyle(item.destructive ? Color.red : Color.primary)
          .padding(.horizontal, 20)
          .padding(.vertical, 6)
          .frame(minHeight: 48)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.vertical, 10)
    .frame(width: width)
    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
  }
}
