import BackgroundTasks
import Darwin
import Flutter
import Metal
import UIKit
import UserNotifications
import os

/// Native iOS / iPadOS Power (`UIDevice.batteryLevel` + `ProcessInfo.isLowPowerModeEnabled`),
/// Jetsam Memory Headroom (`os_proc_available_memory()`), Hardware (`MTLCreateSystemDefaultDevice`),
/// Background Processing (`BGTaskScheduler`), Notifications (`UNUserNotificationCenter`), and
/// external URL opening bridge.
final class ApplePowerAndHardwareHandler {
  static let powerChannelName = "dev.folioagent.app/power"
  static let hardwareChannelName = "dev.folioagent.app/hardware"
  static let backgroundSyncChannelName = "dev.folioagent.app/background_sync"
  static let notificationsChannelName = "dev.folioagent.app/notifications"
  static let updateChannelName = "dev.folioagent.app/app_update"
  static let bgProcessingTaskIdentifier = "dev.agapa.folioagent.background_sync"

  private let powerChannel: FlutterMethodChannel
  private let hardwareChannel: FlutterMethodChannel
  private let backgroundSyncChannel: FlutterMethodChannel
  private let notificationsChannel: FlutterMethodChannel
  private let updateChannel: FlutterMethodChannel

  private var memoryPressureSource: DispatchSourceMemoryPressure?
  private var observers: [NSObjectProtocol] = []
  private var activeBgTasks: [String: UIBackgroundTaskIdentifier] = [:]

  init(messenger: FlutterBinaryMessenger) {
    self.powerChannel = FlutterMethodChannel(name: Self.powerChannelName, binaryMessenger: messenger)
    self.hardwareChannel = FlutterMethodChannel(name: Self.hardwareChannelName, binaryMessenger: messenger)
    self.backgroundSyncChannel = FlutterMethodChannel(name: Self.backgroundSyncChannelName, binaryMessenger: messenger)
    self.notificationsChannel = FlutterMethodChannel(name: Self.notificationsChannelName, binaryMessenger: messenger)
    self.updateChannel = FlutterMethodChannel(name: Self.updateChannelName, binaryMessenger: messenger)

    self.powerChannel.setMethodCallHandler(handlePower)
    self.hardwareChannel.setMethodCallHandler(handleHardware)
    self.backgroundSyncChannel.setMethodCallHandler(handleBackgroundSync)
    self.notificationsChannel.setMethodCallHandler(handleNotifications)
    self.updateChannel.setMethodCallHandler(handleUpdate)

    UIDevice.current.isBatteryMonitoringEnabled = true
    startObservers()
  }

  deinit {
    memoryPressureSource?.cancel()
    for obs in observers {
      NotificationCenter.default.removeObserver(obs)
    }
    for (_, taskId) in activeBgTasks {
      UIApplication.shared.endBackgroundTask(taskId)
    }
    activeBgTasks.removeAll()
  }

  /// Registers the iOS `BGProcessingTask` handler during `didFinishLaunchingWithOptions`.
  func registerBackgroundTasks() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgProcessingTaskIdentifier, using: nil) { [weak self] task in
      guard let processingTask = task as? BGProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      self?.handleBackgroundProcessingTask(processingTask)
    }
  }

  private func handleBackgroundProcessingTask(_ task: BGProcessingTask) {
    task.expirationHandler = {
      task.setTaskCompleted(success: false)
    }
    DispatchQueue.main.async {
      self.backgroundSyncChannel.invokeMethod("onBackgroundSyncRequested", arguments: ["source": "ios_bg_processing_task"])
      task.setTaskCompleted(success: true)
    }
  }

  private func startObservers() {
    let nc = NotificationCenter.default
    let powerChanged: (Notification) -> Void = { [weak self] _ in
      guard let self else { return }
      self.powerChannel.invokeMethod("onPowerStateChanged", arguments: Self.readPowerState())
    }
    observers.append(nc.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main, using: powerChanged))
    observers.append(nc.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main, using: powerChanged))
    observers.append(nc.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: powerChanged))

    observers.append(
      nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
        guard let self else { return }
        self.powerChannel.invokeMethod("onMemoryPressure", arguments: Self.readMemoryHeadroom(isWarning: true, isCritical: true))
      }
    )

    let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    source.setEventHandler { [weak self] in
      guard let self else { return }
      let event = source.data
      let snapshot = Self.readMemoryHeadroom(
        isWarning: event.contains(.warning),
        isCritical: event.contains(.critical)
      )
      self.powerChannel.invokeMethod("onMemoryPressure", arguments: snapshot)
    }
    source.resume()
    memoryPressureSource = source
  }

  // MARK: - Power & Jetsam Headroom Channel

  private func handlePower(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getPowerState":
      result(Self.readPowerState())
    case "getMemoryHeadroom":
      result(Self.readMemoryHeadroom(isWarning: false, isCritical: false))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func readPowerState() -> [String: Any] {
    let device = UIDevice.current
    device.isBatteryMonitoringEnabled = true
    let level = device.batteryLevel
    let state = device.batteryState
    let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    let isCharging = state == .charging || state == .full
    let hasBattery = state != .unknown && level >= 0

    var payload: [String: Any] = [
      "hasBattery": hasBattery,
      "isCharging": isCharging,
      "isPowerSaveMode": isLowPower,
      "isLowPowerModeEnabled": isLowPower,
    ]
    if hasBattery {
      payload["batteryPercent"] = min(100, max(0, Int((level * 100.0).rounded())))
    }
    return payload
  }

  private static func readMemoryHeadroom(isWarning: Bool, isCritical: Bool) -> [String: Any] {
    let available = Int64(os_proc_available_memory())
    let total = Int64(ProcessInfo.processInfo.physicalMemory)
    let lowThreshold: Int64 = 256 * 1024 * 1024
    return [
      "availableMemoryBytes": available,
      "totalMemoryBytes": total,
      "isWarning": isWarning || (available > 0 && available < lowThreshold),
      "isCritical": isCritical || (available > 0 && available < (lowThreshold / 2)),
      "thermalState": thermalStateName(),
    ]
  }

  private static func thermalStateName() -> String {
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "nominal"
    }
  }

  // MARK: - Hardware Channel

  private func handleHardware(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "detectHardware":
      let storagePath = args["storagePath"] as? String
      result(Self.detectHardware(storagePath: storagePath))
    case "getAvailableRamBytes":
      result(Int64(os_proc_available_memory()))
    case "getFreeDiskSpaceBytes":
      if let path = args["path"] as? String {
        result(Self.freeDiskSpaceBytes(at: path))
      } else {
        result(nil)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func detectHardware(storagePath: String?) -> [String: Any] {
    let totalRam = Int64(ProcessInfo.processInfo.physicalMemory)
    // `os_proc_available_memory()` reports true iOS Jetsam headroom available to this app.
    let jetsamAvailable = Int64(os_proc_available_memory())
    let cores = ProcessInfo.processInfo.activeProcessorCount

    var payload: [String: Any] = [
      "totalRamBytes": totalRam,
      "availableRamBytes": jetsamAvailable > 0 ? jetsamAvailable : (totalRam / 3),
      "cpuCores": cores,
      "cpuArchitecture": "arm64",
      "simdFeatures": ["NEON", "DotProd", "FP16"],
      "osName": UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS",
      "isLowMemoryDevice": totalRam <= 4 * 1024 * 1024 * 1024,
    ]

    if let path = storagePath, let freeBytes = freeDiskSpaceBytes(at: path) {
      payload["freeDiskBytes"] = freeBytes
    }

    if let metalDevice = MTLCreateSystemDefaultDevice() {
      payload["hasMetal"] = true
      payload["metalDeviceName"] = metalDevice.name
      payload["metalRecommendedMaxWorkingSetBytes"] = Int64(metalDevice.recommendedMaxWorkingSetSize)
      payload["metalHasUnifiedMemory"] = true
    } else {
      payload["hasMetal"] = false
      payload["metalUnavailableReason"] = "Metal GPU unavailable on this iOS simulator/device."
    }

    return payload
  }

  private static func freeDiskSpaceBytes(at path: String) -> Int64? {
    let url = URL(fileURLWithPath: path)
    if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
       let capacity = values.volumeAvailableCapacityForImportantUsage
    {
      return capacity
    }
    if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path),
       let freeSize = attrs[.systemFreeSize] as? NSNumber
    {
      return freeSize.int64Value
    }
    return nil
  }

  // MARK: - Background Sync Channel (`BGTaskScheduler`)

  private func handleBackgroundSync(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "configurePeriodicSync":
      let enabled = (args["enabled"] as? Bool) ?? false
      let intervalSeconds = (args["intervalSeconds"] as? NSNumber)?.doubleValue ?? 1800.0
      let requiresPower = (args["requiresExternalPower"] as? Bool) ?? false
      if !enabled {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.bgProcessingTaskIdentifier)
        result(nil)
        return
      }
      let request = BGProcessingTaskRequest(identifier: Self.bgProcessingTaskIdentifier)
      request.requiresNetworkConnectivity = false
      request.requiresExternalPower = requiresPower
      request.earliestBeginDate = Date(timeIntervalSinceNow: max(900.0, intervalSeconds))
      do {
        try BGTaskScheduler.shared.submit(request)
      } catch {
        // Simulator / restricted background refresh degrades cleanly.
      }
      result(nil)
    case "beginBackgroundTask":
      let taskKey = (args["taskId"] as? String) ?? UUID().uuidString
      if activeBgTasks[taskKey] == nil {
        let bgId = UIApplication.shared.beginBackgroundTask(withName: "folio_\(taskKey)") { [weak self] in
          if let expiredId = self?.activeBgTasks.removeValue(forKey: taskKey) {
            UIApplication.shared.endBackgroundTask(expiredId)
          }
        }
        if bgId != .invalid {
          activeBgTasks[taskKey] = bgId
        }
      }
      result(nil)
    case "updateBackgroundTask":
      result(nil)
    case "endBackgroundTask":
      if let taskKey = args["taskId"] as? String,
         let bgId = activeBgTasks.removeValue(forKey: taskKey)
      {
        UIApplication.shared.endBackgroundTask(bgId)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Notifications Channel

  private func handleNotifications(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "checkPermission":
      center.getNotificationSettings { settings in
        let status: String
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
          status = "granted"
        case .denied:
          status = "permanentlyDenied"
        case .notDetermined:
          status = "denied"
        @unknown default:
          status = "unsupported"
        }
        DispatchQueue.main.async { result(status) }
      }
    case "requestPermission":
      center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }
    case "showNotification":
      let id = String((args["id"] as? Int) ?? Int(Date().timeIntervalSince1970))
      let title = (args["title"] as? String) ?? "FolioAgent"
      let body = (args["body"] as? String) ?? ""
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      let req = UNNotificationRequest(identifier: "folio_\(id)", content: content, trigger: nil)
      center.add(req) { _ in
        DispatchQueue.main.async { result(nil) }
      }
    case "cancelNotification":
      if let id = args["id"] as? Int {
        center.removeDeliveredNotifications(withIdentifiers: ["folio_\(id)"])
      }
      result(nil)
    case "cancelAll":
      center.removeAllDeliveredNotifications()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - External URL Channel (GitHub Releases / TestFlight)

  private func handleUpdate(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "openUrl",
          let args = call.arguments as? [String: Any],
          let rawUrl = args["url"] as? String,
          let url = URL(string: rawUrl)
    else {
      result(FlutterMethodNotImplemented)
      return
    }
    DispatchQueue.main.async {
      UIApplication.shared.open(url, options: [:]) { success in
        if success {
          result(nil)
        } else {
          result(FlutterError(code: "OPEN_URL_FAILED", message: "Could not open URL in Safari.", details: nil))
        }
      }
    }
  }
}
