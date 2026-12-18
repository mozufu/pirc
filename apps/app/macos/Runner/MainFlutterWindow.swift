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
