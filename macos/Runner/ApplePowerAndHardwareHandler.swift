import Cocoa
import Darwin
import FlutterMacOS
import IOKit.ps
import Metal
import UserNotifications

/// Native macOS Power (`IOPSCopyPowerSourcesInfo` + `ProcessInfo.isLowPowerModeEnabled`),
/// Hardware (`MTLCreateSystemDefaultDevice` + `vm_statistics64`), Local Notifications
/// (`UNUserNotificationCenter`), and Menu-Bar Tray (`NSStatusItem`) bridge.
final class ApplePowerAndHardwareHandler {
  static let powerChannelName = "dev.folioagent.app/power"
  static let hardwareChannelName = "dev.folioagent.app/hardware"
  static let notificationsChannelName = "dev.folioagent.app/notifications"
  static let trayChannelName = "dev.folioagent.app/tray_hotkey"

  private let powerChannel: FlutterMethodChannel
  private let hardwareChannel: FlutterMethodChannel
  private let notificationsChannel: FlutterMethodChannel
  private let trayChannel: FlutterMethodChannel

  private var memoryPressureSource: DispatchSourceMemoryPressure?
  private var lowPowerObserver: NSObjectProtocol?
  private var statusItem: NSStatusItem?

  init(messenger: FlutterBinaryMessenger) {
    self.powerChannel = FlutterMethodChannel(name: Self.powerChannelName, binaryMessenger: messenger)
    self.hardwareChannel = FlutterMethodChannel(name: Self.hardwareChannelName, binaryMessenger: messenger)
    self.notificationsChannel = FlutterMethodChannel(name: Self.notificationsChannelName, binaryMessenger: messenger)
    self.trayChannel = FlutterMethodChannel(name: Self.trayChannelName, binaryMessenger: messenger)

    self.powerChannel.setMethodCallHandler(handlePower)
    self.hardwareChannel.setMethodCallHandler(handleHardware)
    self.notificationsChannel.setMethodCallHandler(handleNotifications)
    self.trayChannel.setMethodCallHandler(handleTray)

    startObservers()
  }

  deinit {
    memoryPressureSource?.cancel()
    if let obs = lowPowerObserver {
      NotificationCenter.default.removeObserver(obs)
    }
    if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
    }
  }

  private func startObservers() {
    if #available(macOS 12.0, *) {
      lowPowerObserver = NotificationCenter.default.addObserver(
        forName: Notification.Name.NSProcessInfoPowerStateDidChange,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        guard let self else { return }
        self.powerChannel.invokeMethod("onPowerStateChanged", arguments: Self.readPowerState())
      }
    }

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

  // MARK: - Power Channel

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
    var hasBattery = false
    var isCharging = true
    var batteryPercent: Int? = nil

    if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
       let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
    {
      for item in list {
        guard let desc = IOPSGetPowerSourceDescription(snapshot, item)?.takeUnretainedValue() as? [String: Any] else {
          continue
        }
        let type = (desc[kIOPSTypeKey as String] as? String) ?? ""
        if type == (kIOPSInternalBatteryType as String) {
          hasBattery = true
          if let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
             let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int,
             maxCap > 0
          {
            batteryPercent = min(100, max(0, (cur * 100) / maxCap))
          }
          let state = (desc[kIOPSPowerSourceStateKey as String] as? String) ?? ""
          let chargingFlag = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
          isCharging = chargingFlag || state == (kIOPSACPowerValue as String)
          break
        }
      }
    }

    var isLowPower = false
    if #available(macOS 12.0, *) {
      isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var payload: [String: Any] = [
      "hasBattery": hasBattery,
      "isCharging": isCharging,
      "isPowerSaveMode": isLowPower,
      "isLowPowerModeEnabled": isLowPower,
    ]
    if let pct = batteryPercent {
      payload["batteryPercent"] = pct
    }
    return payload
  }

  private static func readMemoryHeadroom(isWarning: Bool, isCritical: Bool) -> [String: Any] {
    let total = Int64(ProcessInfo.processInfo.physicalMemory)
    let available = readAvailableMemoryBytes()
    return [
      "availableMemoryBytes": available,
      "totalMemoryBytes": total,
      "isWarning": isWarning,
      "isCritical": isCritical,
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
      result(Self.readAvailableMemoryBytes())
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
    let availableRam = readAvailableMemoryBytes()
    let cores = ProcessInfo.processInfo.activeProcessorCount

    #if arch(arm64)
    let arch = "arm64"
    let simd = ["NEON", "DotProd", "FP16"]
    #else
    let arch = "x64"
    let simd = ["AVX2"]
    #endif

    var payload: [String: Any] = [
      "totalRamBytes": totalRam,
      "availableRamBytes": availableRam,
      "cpuCores": cores,
      "cpuArchitecture": arch,
      "simdFeatures": simd,
      "osName": "macOS",
      "isLowMemoryDevice": totalRam <= 4 * 1024 * 1024 * 1024,
    ]

    if let path = storagePath, let freeBytes = freeDiskSpaceBytes(at: path) {
      payload["freeDiskBytes"] = freeBytes
    }

    if let metalDevice = MTLCreateSystemDefaultDevice() {
      payload["hasMetal"] = true
      payload["metalDeviceName"] = metalDevice.name
      payload["metalRecommendedMaxWorkingSetBytes"] = Int64(metalDevice.recommendedMaxWorkingSetSize)
      payload["metalHasUnifiedMemory"] = metalDevice.hasUnifiedMemory
    } else {
      payload["hasMetal"] = false
      payload["metalUnavailableReason"] = "No Metal-capable GPU was reported by MTLCreateSystemDefaultDevice()."
    }

    return payload
  }

  private static func readAvailableMemoryBytes() -> Int64 {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
    let kr = withUnsafeMutablePointer(to: &stats) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
      }
    }
    if kr == KERN_SUCCESS {
      let pageSize = Int64(vm_kernel_page_size)
      let freePages = Int64(stats.free_count) + Int64(stats.inactive_count) + Int64(stats.purgeable_count)
      let computed = freePages * pageSize
      if computed > 0 {
        return computed
      }
    }
    return Int64(ProcessInfo.processInfo.physicalMemory / 2)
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

  // MARK: - Menu-Bar Status Item (`NSStatusItem`)

  private func handleTray(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "configure", let args = call.arguments as? [String: Any] else {
      result(FlutterMethodNotImplemented)
      return
    }
    let enabled = (args["trayEnabled"] as? Bool) ?? false
    DispatchQueue.main.async {
      if enabled {
        self.installStatusItemIfNeeded()
      } else if let item = self.statusItem {
        NSStatusBar.system.removeStatusItem(item)
        self.statusItem = nil
      }
      result(true)
    }
  }

  private func installStatusItemIfNeeded() {
    guard statusItem == nil else { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.title = "F"
    item.button?.toolTip = "FolioAgent"

    let menu = NSMenu()
    let quickSearch = NSMenuItem(title: "Quick Search", action: #selector(onQuickSearchMenu), keyEquivalent: "")
    quickSearch.target = self
    let showApp = NSMenuItem(title: "Open FolioAgent", action: #selector(onShowMainWindow), keyEquivalent: "")
    showApp.target = self
    let quitApp = NSMenuItem(title: "Quit FolioAgent", action: #selector(onQuitMenu), keyEquivalent: "q")
    quitApp.target = self

    menu.addItem(quickSearch)
    menu.addItem(showApp)
    menu.addItem(NSMenuItem.separator())
    menu.addItem(quitApp)
    item.menu = menu
    statusItem = item
  }

  @objc private func onQuickSearchMenu() {
    NSApp.activate(ignoringOtherApps: true)
    trayChannel.invokeMethod("onTrayEvent", arguments: "show_quick_search")
  }

  @objc private func onShowMainWindow() {
    NSApp.activate(ignoringOtherApps: true)
    trayChannel.invokeMethod("onTrayEvent", arguments: "show_main_window")
  }

  @objc private func onQuitMenu() {
    trayChannel.invokeMethod("onTrayEvent", arguments: "quit")
    NSApp.terminate(nil)
  }
}
