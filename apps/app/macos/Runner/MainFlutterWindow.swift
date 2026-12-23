import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    AppIconChannel.register(with: flutterViewController.engine.binaryMessenger)
    LinksChannel.register(with: flutterViewController.engine.binaryMessenger)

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
