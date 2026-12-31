import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private static let shareChannelName = "dev.folioagent.app/share_capture"
  private static let appGroupId = "group.dev.agapa.folioagent"

  private var shareChannel: FlutterMethodChannel?
  private var pendingInitialShare: [String: Any]?
  private var visionOcrHandler: AppleVisionOcrHandler?
  private var bookmarkFileSystemHandler: AppleBookmarkFileSystemHandler?
  private var powerAndHardwareHandler: ApplePowerAndHardwareHandler?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let messenger = controller.binaryMessenger

      self.visionOcrHandler = AppleVisionOcrHandler(messenger: messenger)
      self.bookmarkFileSystemHandler = AppleBookmarkFileSystemHandler(
        messenger: messenger,
        rootViewController: controller
      )
      let powerHandler = ApplePowerAndHardwareHandler(messenger: messenger)
      powerHandler.registerBackgroundTasks()
      self.powerAndHardwareHandler = powerHandler

      let channel = FlutterMethodChannel(
        name: Self.shareChannelName,
        binaryMessenger: messenger
      )
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self else {
          result(nil)
          return
        }
        if call.method == "consumeInitialShare" {
          let payload = self.pendingInitialShare ?? self.readStagedAppGroupShare()
          self.pendingInitialShare = nil
          result(payload)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
      self.shareChannel = channel
    }

    self.pendingInitialShare = readStagedAppGroupShare()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if url.scheme == "folioagent" && url.host == "share" {
      if let payload = readStagedAppGroupShare() {
        if let channel = shareChannel {
          channel.invokeMethod("onShareReceived", arguments: payload)
        } else {
          pendingInitialShare = payload
        }
      }
      return true
    }
    return super.application(app, open: url, options: options)
  }

  /// Reads and clears any staged payload written by `dev.agapa.folioagent.ShareExtension`
  /// inside the shared App Group container.
  private func readStagedAppGroupShare() -> [String: Any]? {
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: Self.appGroupId
    ) else {
      return nil
    }
    let manifestUrl = container
      .appendingPathComponent("ShareInbox", isDirectory: true)
      .appendingPathComponent("pending_share.json")
    guard FileManager.default.fileExists(atPath: manifestUrl.path),
          let data = try? Data(contentsOf: manifestUrl),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return nil
    }
    try? FileManager.default.removeItem(at: manifestUrl)
    return json
  }
}
