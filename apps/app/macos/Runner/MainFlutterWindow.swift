import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    AppIconChannel.register(with: flutterViewController.engine.binaryMessenger)
    LinksChannel.register(with: flutterViewController.engine.binaryMessenger)
    TimeZoneChannel.register(with: flutterViewController.engine.binaryMessenger)
    // Before the app finishes launching, so that the click that opened it arrives.
    NotificationsChannel.shared.register(with: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// The Dock icon (`org.mozufu.pirc/appicon`): `select` with `variant` `dark` or `light`.
/// Dark is the bundle icon (the AppIcon set); light is the AppIconLight image set. The
/// change lasts while the app runs: the Dock shows the bundle icon again after a launch.
enum AppIconChannel {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "org.mozufu.pirc/appicon", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "select" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let variant = (call.arguments as? [String: Any])?["variant"] as? String
      switch variant {
      case "dark":
        // nil restores the icon of the bundle.
        NSApplication.shared.applicationIconImage = nil
        result(nil)
      case "light":
        guard let image = NSImage(named: "AppIconLight") else {
          result(FlutterError(code: "NO_ICON", message: "AppIconLight is missing", details: nil))
          return
        }
        NSApplication.shared.applicationIconImage = image
        result(nil)
      default:
        result(FlutterError(code: "BAD_ARGUMENT", message: "variant is dark or light", details: nil))
      }
    }
  }
}

/// The device's time zone (`org.mozufu.pirc/timezone`): `name` answers its IANA name,
/// which Dart's `DateTime` does not give.
enum TimeZoneChannel {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "org.mozufu.pirc/timezone", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "name" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(TimeZone.autoupdatingCurrent.identifier)
    }
  }
}

/// Addresses out to the browser (`org.mozufu.pirc/links`): `openBrowser {url}` opens an
/// http(s) address, such as the pairing approval page. Errors: `INVALID`, `NO_BROWSER`.
/// The app registers no URL scheme on macOS, so no link comes in and `initialLink`
/// answers nil.
enum LinksChannel {
  private static let maxAddressLength = 4096

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "org.mozufu.pirc/links", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "initialLink":
        result(nil)
      case "openBrowser":
        let text = (call.arguments as? [String: Any])?["url"] as? String
        guard let url = text.flatMap(browserAddress) else {
          result(FlutterError(code: "INVALID", message: "url must be an http or https address", details: nil))
          return
        }
        if NSWorkspace.shared.open(url) {
          result(nil)
        } else {
          result(FlutterError(code: "NO_BROWSER", message: "No app can open this address", details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// An address the browser may open: http or https with a host.
  private static func browserAddress(_ text: String) -> URL? {
    guard text.count <= maxAddressLength, let url = URL(string: text),
      let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
      url.host?.isEmpty == false
    else { return nil }
    return url
  }
}

/// Notifications the app shows itself while it runs (`org.mozufu.pirc/notifications`; macOS
/// has no push). Methods: `permission` and `requestPermission` answer `{granted, canAsk}`,
/// `openSettings`, `initialOpen`, `show {id, title, body, target}`, `remove {ids}` and
/// `removeAll`. A click brings the window forward and calls `open` with the target; a click
/// before Dart listens is kept for `initialOpen`. `resumed` is called when the app becomes
/// active, as the permission may have changed in System Settings meanwhile.
/// Errors: `INVALID`, `NOT_ASKED`, `NOT_SHOWN`.
final class NotificationsChannel: NSObject, UNUserNotificationCenterDelegate {
  static let shared = NotificationsChannel()

  private var channel: FlutterMethodChannel?
  private var waitingTarget: String?
  private var dartListens = false

  private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.mozufu.pirc/notifications", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [unowned self] call, result in
      handle(call, result: result)
    }
    center.delegate = self
    NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      self.channel?.invokeMethod("resumed", arguments: nil)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    switch call.method {
    case "permission":
      permission { map, _ in result(map) }
    case "requestPermission":
      // Shows the system's prompt the first time; Dart calls this on the user's tap only.
      center.requestAuthorization(options: [.alert, .sound]) { [unowned self] _, error in
        permission { map, asked in
          if let error = error, !asked {
            result(
              FlutterError(code: "NOT_ASKED", message: error.localizedDescription, details: nil))
          } else {
            result(map)
          }
        }
      }
    case "openSettings":
      openSettings()
      result(nil)
    case "initialOpen":
      dartListens = true
      result(waitingTarget)
      waitingTarget = nil
    case "show":
      guard let id = arguments?["id"] as? String, let title = arguments?["title"] as? String,
        let body = arguments?["body"] as? String, let target = arguments?["target"] as? String
      else {
        result(FlutterError(code: "INVALID", message: "id, title, body and target", details: nil))
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.sound = .default
      content.userInfo = ["target": target]
      center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
        DispatchQueue.main.async {
          if let error = error {
            result(
              FlutterError(code: "NOT_SHOWN", message: error.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      }
    case "remove":
      guard let ids = arguments?["ids"] as? [String] else {
        result(FlutterError(code: "INVALID", message: "ids", details: nil))
        return
      }
      center.removePendingNotificationRequests(withIdentifiers: ids)
      center.removeDeliveredNotifications(withIdentifiers: ids)
      result(nil)
    case "removeAll":
      center.removeAllPendingNotificationRequests()
      center.removeAllDeliveredNotifications()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// `granted` and `canAsk` on the main thread; `asked` once the user has answered.
  private func permission(_ done: @escaping ([String: Bool], _ asked: Bool) -> Void) {
    center.getNotificationSettings { settings in
      let status = settings.authorizationStatus
      DispatchQueue.main.async {
        done(
          [
            "granted": status == .authorized || status == .provisional,
            "canAsk": status == .notDetermined,
          ], status != .notDetermined)
      }
    }
  }

  /// The app's page under System Settings, Notifications.
  private func openSettings() {
    let pane: String
    if #available(macOS 13.0, *) {
      pane = "com.apple.Notifications-Settings.extension"
    } else {
      pane = "com.apple.preference.notifications"
    }
    let app = Bundle.main.bundleIdentifier ?? ""
    if let url = URL(string: "x-apple.systempreferences:\(pane)?id=\(app)") {
      NSWorkspace.shared.open(url)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let target = response.notification.request.content.userInfo["target"] as? String
    let clicked = response.actionIdentifier == UNNotificationDefaultActionIdentifier
    DispatchQueue.main.async { [unowned self] in
      if clicked {
        bringForward()
        if let target = target { deliver(target) }
      }
      completionHandler()
    }
  }

  private func bringForward() {
    NSApp.unhide(nil)
    for window in NSApp.windows where window is MainFlutterWindow {
      window.deminiaturize(nil)
      window.makeKeyAndOrderFront(nil)
    }
    NSApp.activate(ignoringOtherApps: true)
  }

  private func deliver(_ target: String) {
    if dartListens {
      channel?.invokeMethod("open", arguments: target)
    } else {
      waitingTarget = target
    }
  }
}
