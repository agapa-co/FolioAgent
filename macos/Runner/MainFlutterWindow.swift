import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var visionOcrHandler: AppleVisionOcrHandler?
  private var bookmarkFileSystemHandler: AppleBookmarkFileSystemHandler?
  private var powerAndHardwareHandler: ApplePowerAndHardwareHandler?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.titlebarAppearsTransparent = true

    RegisterGeneratedPlugins(registry: flutterViewController)

    let messenger = flutterViewController.engine.binaryMessenger
    self.visionOcrHandler = AppleVisionOcrHandler(messenger: messenger)
    self.bookmarkFileSystemHandler = AppleBookmarkFileSystemHandler(messenger: messenger, window: self)
    self.powerAndHardwareHandler = ApplePowerAndHardwareHandler(messenger: messenger)

    let chromeChannel = FlutterMethodChannel(
      name: "dev.folioagent.app/window_chrome",
      binaryMessenger: messenger
    )
    chromeChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "applyChromeStyle":
        let isDark = (args?["isDark"] as? Bool) ?? false
        self.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        if let argb = (args?["backgroundArgb"] as? NSNumber)?.uint32Value {
          let r = CGFloat((argb >> 16) & 0xFF) / 255.0
          let g = CGFloat((argb >> 8) & 0xFF) / 255.0
          let b = CGFloat(argb & 0xFF) / 255.0
          self.backgroundColor = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        }
        result(nil)
      case "setWindowTitle":
        if let title = args?["title"] as? String {
          self.title = title
        }
        result(nil)
      case "showWindowMenu":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
