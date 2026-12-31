import Darwin
import Flutter
import UIKit
import UniformTypeIdentifiers

/// Native iOS / iPadOS security-scoped bookmark & POSIX file-descriptor filesystem bridge
/// (`dev.folioagent.app/apple_bookmarks`).
///
/// Uses `UIDocumentPickerViewController` (`[.folder]`, UTTypes, and export mode), persists
/// security-scoped bookmarks (`URL.bookmarkData(options:.minimalBookmark)`), refreshes stale
/// bookmarks automatically, and hands detached read-only POSIX file descriptors to `libfolio_rust`
/// (`folio_fs` / `folio_extract`) without copying user files.
final class AppleBookmarkFileSystemHandler: NSObject, UIDocumentPickerDelegate, UIDocumentInteractionControllerDelegate {
  static let channelName = "dev.folioagent.app/apple_bookmarks"

  private enum ActivePickerMode {
    case singleFolder
    case multiFolder
    case files
    case exportFile
  }

  private struct OpenFdLease {
    let fd: Int32
    let scopedUrl: URL?
  }

  private let channel: FlutterMethodChannel
  private weak var rootViewController: UIViewController?
  private let ioQueue = DispatchQueue(label: "dev.agapa.folioagent.ios_bookmarks_io", qos: .userInitiated)
  private let lock = NSLock()
  private var bookmarks: [String: Data] = [:]
  private var openFdLeases: [String: OpenFdLease] = [:]

  private var pendingPickerResult: FlutterResult?
  private var activePickerMode: ActivePickerMode?
  private var activeInteractionController: UIDocumentInteractionController?

  init(messenger: FlutterBinaryMessenger, rootViewController: UIViewController?) {
    self.rootViewController = rootViewController
    self.channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    self.bookmarks = Self.loadPersistedBookmarks()
    super.init()
    self.channel.setMethodCallHandler(handle)
  }

  deinit {
    lock.lock()
    let leases = openFdLeases
    openFdLeases.removeAll()
    lock.unlock()
    for (_, lease) in leases {
      Darwin.close(lease.fd)
      lease.scopedUrl?.stopAccessingSecurityScopedResource()
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "pickFolder":
      presentFolderPicker(allowMultiple: false, result: result)
    case "pickFolders":
      presentFolderPicker(allowMultiple: true, result: result)
    case "pickFiles":
      presentFilePicker(args: args, result: result)
    case "exportFile":
      presentExportPicker(args: args, result: result)
    case "checkFolderAccess":
      ioQueue.async {
        let status = self.checkAccess(args: args, expectDirectory: true)
        DispatchQueue.main.async { result(status) }
      }
    case "checkFileAvailability":
      ioQueue.async {
        let status = self.checkAccess(args: args, expectDirectory: false)
        DispatchQueue.main.async { result(status) }
      }
    case "hasPersistedBookmark":
      ioQueue.async {
        let has = self.hasBookmark(args: args)
        DispatchQueue.main.async { result(has) }
      }
    case "releaseBookmark":
      ioQueue.async {
        self.removeBookmark(args: args)
        DispatchQueue.main.async { result(nil) }
      }
    case "listFilesRecursively":
      ioQueue.async {
        do {
          let items = try self.listFilesRecursively(args: args)
          DispatchQueue.main.async { result(items) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "LIST_ERROR", message: error.localizedDescription, details: nil))
          }
        }
      }
    case "getFileMetadata":
      ioQueue.async {
        let meta = self.getFileMetadata(args: args)
        DispatchQueue.main.async { result(meta) }
      }
    case "readChunk":
      ioQueue.async {
        do {
          let bytes = try self.readChunk(args: args)
          DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: bytes)) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "READ_ERROR", message: error.localizedDescription, details: nil))
          }
        }
      }
    case "openReadOnlyFd":
      ioQueue.async {
        let payload = self.openReadOnlyDetachedFd(args: args)
        DispatchQueue.main.async { result(payload) }
      }
    case "openFileDescriptor":
      ioQueue.async {
        do {
          let payload = try self.openManagedFileDescriptor(args: args)
          DispatchQueue.main.async { result(payload) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "PERMISSION_DENIED", message: error.localizedDescription, details: nil))
          }
        }
      }
    case "closeFileDescriptor":
      let handleId = (args["handleId"] as? String) ?? ""
      ioQueue.async {
        self.closeManagedFileDescriptor(handleId: handleId)
        DispatchQueue.main.async { result(nil) }
      }
    case "deleteDocument":
      ioQueue.async {
        do {
          try self.deleteDocument(args: args)
          DispatchQueue.main.async { result(true) }
        } catch let nsErr as NSError {
          let code = nsErr.code == NSFileNoSuchFileError ? "NOT_FOUND" : "PERMISSION_DENIED"
          DispatchQueue.main.async {
            result(FlutterError(code: code, message: nsErr.localizedDescription, details: nil))
          }
        }
      }
    case "openDocument":
      DispatchQueue.main.async {
        self.openDocument(args: args, result: result)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - UIDocumentPickerViewController

  private func presentFolderPicker(allowMultiple: Bool, result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard let presenter = self.topViewController() else {
        result(FlutterError(code: "NO_PRESENTER", message: "No active iOS view controller to present folder picker.", details: nil))
        return
      }
      self.pendingPickerResult = result
      self.activePickerMode = allowMultiple ? .multiFolder : .singleFolder
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
      picker.allowsMultipleSelection = allowMultiple
      picker.delegate = self
      presenter.present(picker, animated: true)
    }
  }

  private func presentFilePicker(args: [String: Any], result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard let presenter = self.topViewController() else {
        result(FlutterError(code: "NO_PRESENTER", message: "No active iOS view controller to present file picker.", details: nil))
        return
      }
      let extensions = (args["extensions"] as? [String]) ?? []
      let types = extensions.compactMap { UTType(filenameExtension: $0.lowercased()) }
      let contentTypes: [UTType] = types.isEmpty ? [.item] : types

      self.pendingPickerResult = result
      self.activePickerMode = .files
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: false)
      picker.allowsMultipleSelection = (args["allowMultiple"] as? Bool) ?? false
      picker.delegate = self
      presenter.present(picker, animated: true)
    }
  }

  private func presentExportPicker(args: [String: Any], result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard let sourcePath = args["sourcePath"] as? String, !sourcePath.isEmpty,
            let presenter = self.topViewController()
      else {
        result(nil)
        return
      }
      self.pendingPickerResult = result
      self.activePickerMode = .exportFile
      let picker = UIDocumentPickerViewController(forExporting: [URL(fileURLWithPath: sourcePath)], asCopy: true)
      picker.delegate = self
      presenter.present(picker, animated: true)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let callback = pendingPickerResult, let mode = activePickerMode else { return }
    pendingPickerResult = nil
    activePickerMode = nil

    switch mode {
    case .singleFolder:
      guard let url = urls.first else {
        callback(nil)
        return
      }
      storeSecurityScopedBookmark(for: url)
      callback(["path": url.path, "displayName": url.lastPathComponent])
    case .multiFolder:
      let list: [[String: Any]] = urls.map { url in
        storeSecurityScopedBookmark(for: url)
        return ["path": url.path, "displayName": url.lastPathComponent]
      }
      callback(list)
    case .files:
      let list: [[String: Any]] = urls.map { url in
        storeSecurityScopedBookmark(for: url)
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        var entry: [String: Any] = [
          "path": url.path,
          "displayName": url.lastPathComponent,
          "mimeType": mime,
        ]
        if let size = size {
          entry["sizeBytes"] = size
        }
        return entry
      }
      callback(list)
    case .exportFile:
      if let url = urls.first {
        callback(["path": url.path, "displayName": url.lastPathComponent])
      } else {
        callback(nil)
      }
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard let callback = pendingPickerResult, let mode = activePickerMode else { return }
    pendingPickerResult = nil
    activePickerMode = nil
    switch mode {
    case .multiFolder, .files:
      callback([])
    case .singleFolder, .exportFile:
      callback(nil)
    }
  }

  // MARK: - Bookmark Resolution & Scoped Execution

  private func withSecurityScope<T>(args: [String: Any], _ body: (URL) throws -> T) rethrows -> T {
    guard let rawPath = (args["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !rawPath.isEmpty
    else {
      return try body(URL(fileURLWithPath: ""))
    }
    let rootFolderPath = (args["rootFolderPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

    if let scopedRoot = resolveScopedUrl(forPath: rawPath, rootFolderPath: rootFolderPath) {
      let started = scopedRoot.startAccessingSecurityScopedResource()
      defer {
        if started { scopedRoot.stopAccessingSecurityScopedResource() }
      }
      return try body(URL(fileURLWithPath: rawPath))
    }
    return try body(URL(fileURLWithPath: rawPath))
  }

  private func resolveScopedUrl(forPath path: String, rootFolderPath: String?) -> URL? {
    let candidates = [path, rootFolderPath].compactMap { $0 }.filter { !$0.isEmpty }
    lock.lock()
    let snapshot = bookmarks
    lock.unlock()

    for key in candidates {
      if let data = snapshot[key], let resolved = resolveBookmarkData(data, key: key) {
        return resolved
      }
    }
    let sortedKeys = snapshot.keys.sorted { $0.count > $1.count }
    for key in sortedKeys {
      if path == key || path.hasPrefix(key.hasSuffix("/") ? key : key + "/") {
        if let data = snapshot[key], let resolved = resolveBookmarkData(data, key: key) {
          return resolved
        }
      }
    }
    return nil
  }

  private func resolveBookmarkData(_ data: Data, key: String) -> URL? {
    var isStale = false
    guard let url = try? URL(
      resolvingBookmarkData: data,
      options: [],
      relativeTo: nil,
      bookmarkDataIsStale: &isStale
    ) else {
      return nil
    }
    if isStale {
      let started = url.startAccessingSecurityScopedResource()
      if let refreshed = try? url.bookmarkData(
        options: [.minimalBookmark],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      ) {
        lock.lock()
        bookmarks[key] = refreshed
        let copy = bookmarks
        lock.unlock()
        Self.savePersistedBookmarks(copy)
      }
      if started { url.stopAccessingSecurityScopedResource() }
    }
    return url
  }

  private func storeSecurityScopedBookmark(for url: URL) {
    let started = url.startAccessingSecurityScopedResource()
    defer { if started { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? url.bookmarkData(
      options: [.minimalBookmark],
      includingResourceValuesForKeys: nil,
      relativeTo: nil
    ) else {
      return
    }
    lock.lock()
    bookmarks[url.path] = data
    let copy = bookmarks
    lock.unlock()
    Self.savePersistedBookmarks(copy)
  }

  private func hasBookmark(args: [String: Any]) -> Bool {
    guard let path = args["path"] as? String else { return false }
    let root = args["rootFolderPath"] as? String
    return resolveScopedUrl(forPath: path, rootFolderPath: root) != nil
  }

  private func removeBookmark(args: [String: Any]) {
    guard let path = args["path"] as? String, !path.isEmpty else { return }
    lock.lock()
    bookmarks.removeValue(forKey: path)
    let copy = bookmarks
    lock.unlock()
    Self.savePersistedBookmarks(copy)
  }

  // MARK: - Filesystem Operations

  private func checkAccess(args: [String: Any], expectDirectory: Bool) -> String {
    return withSecurityScope(args: args) { url in
      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
        return "missing"
      }
      if expectDirectory && !isDir.boolValue {
        return "missing"
      }
      return FileManager.default.isReadableFile(atPath: url.path) ? "accessible" : "permissionRevoked"
    }
  }

  private func listFilesRecursively(args: [String: Any]) throws -> [[String: Any]] {
    return try withSecurityScope(args: args) { rootUrl in
      let fm = FileManager.default
      let rootPath = rootUrl.path
      guard let enumerator = fm.enumerator(
        at: rootUrl,
        includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
        options: [.skipsPackageDescendants]
      ) else {
        return []
      }

      var results: [[String: Any]] = []
      let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

      for case let fileUrl as URL in enumerator {
        guard let values = try? fileUrl.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true
        else {
          continue
        }
        let fullPath = fileUrl.path
        let relative = fullPath.hasPrefix(rootPrefix)
          ? String(fullPath.dropFirst(rootPrefix.count))
          : fileUrl.lastPathComponent
        let mime = UTType(filenameExtension: fileUrl.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let modMs = Int64(((values.contentModificationDate ?? Date(timeIntervalSince1970: 0)).timeIntervalSince1970) * 1000.0)
        results.append([
          "path": fullPath,
          "rootFolderPath": rootPath,
          "relativePath": relative,
          "fileName": fileUrl.lastPathComponent,
          "mimeType": mime,
          "fileSize": values.fileSize ?? 0,
          "lastModifiedMs": modMs,
        ])
      }
      return results
    }
  }

  private func getFileMetadata(args: [String: Any]) -> [String: Any]? {
    return withSecurityScope(args: args) { url in
      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
      else {
        return nil
      }
      let size = isDir.boolValue ? 0 : ((attrs[.size] as? NSNumber)?.int64Value ?? 0)
      let modDate = (attrs[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0)
      let mime = isDir.boolValue
        ? "inode/directory"
        : (UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream")
      return [
        "fileName": url.lastPathComponent,
        "mimeType": mime,
        "fileSize": size,
        "lastModifiedMs": Int64(modDate.timeIntervalSince1970 * 1000.0),
        "isDirectory": isDir.boolValue,
      ]
    }
  }

  private func readChunk(args: [String: Any]) throws -> Data {
    let offset = UInt64(max(0, (args["offset"] as? NSNumber)?.int64Value ?? 0))
    let length = max(0, (args["length"] as? NSNumber)?.intValue ?? 524_288)
    return try withSecurityScope(args: args) { url in
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      try handle.seek(toOffset: offset)
      return (try handle.read(upToCount: length)) ?? Data()
    }
  }

  /// Opens a detached read-only POSIX `fd` while security-scoped access is held;
  /// ownership of the returned `fd` transfers directly to `libfolio_rust`.
  private func openReadOnlyDetachedFd(args: [String: Any]) -> [String: Any]? {
    return withSecurityScope(args: args) { url in
      let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC)
      if fd < 0 { return nil }
      var st = stat()
      let len: Int64 = fstat(fd, &st) == 0 ? Int64(st.st_size) : -1
      return ["fd": Int(fd), "length": len]
    }
  }

  private func openManagedFileDescriptor(args: [String: Any]) throws -> [String: Any] {
    guard let path = args["path"] as? String, !path.isEmpty else {
      throw NSError(domain: "FolioAgent", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing file path."])
    }
    let rootFolderPath = args["rootFolderPath"] as? String
    let scoped = resolveScopedUrl(forPath: path, rootFolderPath: rootFolderPath)
    let started = scoped?.startAccessingSecurityScopedResource() ?? false
    let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC)
    if fd < 0 {
      if started { scoped?.stopAccessingSecurityScopedResource() }
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Could not open file descriptor."])
    }
    var st = stat()
    let len: Int64 = fstat(fd, &st) == 0 ? Int64(st.st_size) : -1
    let handleId = UUID().uuidString
    lock.lock()
    openFdLeases[handleId] = OpenFdLease(fd: fd, scopedUrl: started ? scoped : nil)
    lock.unlock()
    return ["handleId": handleId, "fd": Int(fd), "length": len]
  }

  private func closeManagedFileDescriptor(handleId: String) {
    lock.lock()
    let lease = openFdLeases.removeValue(forKey: handleId)
    lock.unlock()
    if let lease = lease {
      Darwin.close(lease.fd)
      lease.scopedUrl?.stopAccessingSecurityScopedResource()
    }
  }

  private func deleteDocument(args: [String: Any]) throws {
    try withSecurityScope(args: args) { url in
      try FileManager.default.removeItem(at: url)
    }
  }

  private func openDocument(args: [String: Any], result: @escaping FlutterResult) {
    guard let presenter = topViewController() else {
      result(FlutterError(code: "NO_PRESENTER", message: "No active iOS view controller to preview document.", details: nil))
      return
    }
    let opened = withSecurityScope(args: args) { url -> Bool in
      let controller = UIDocumentInteractionController(url: url)
      controller.delegate = self
      self.activeInteractionController = controller
      return controller.presentPreview(animated: true)
        || controller.presentOptionsMenu(from: presenter.view.bounds, in: presenter.view, animated: true)
    }
    if opened {
      result(nil)
    } else {
      result(FlutterError(code: "OPEN_ERROR", message: "No installed iOS app could preview this document.", details: nil))
    }
  }

  func documentInteractionControllerViewControllerForPreview(_ controller: UIDocumentInteractionController) -> UIViewController {
    return topViewController() ?? UIViewController()
  }

  private func topViewController() -> UIViewController? {
    var top = rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  // MARK: - Persistence

  private static func bookmarkStoreUrl() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    let dir = base.appendingPathComponent("dev.agapa.folioagent", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("apple_security_bookmarks.json")
  }

  private static func loadPersistedBookmarks() -> [String: Data] {
    let url = bookmarkStoreUrl()
    guard let raw = try? Data(contentsOf: url),
          let dict = try? JSONSerialization.jsonObject(with: raw) as? [String: String]
    else {
      return [:]
    }
    var out: [String: Data] = [:]
    for (k, b64) in dict {
      if let data = Data(base64Encoded: b64) {
        out[k] = data
      }
    }
    return out
  }

  private static func savePersistedBookmarks(_ map: [String: Data]) {
    let encoded = map.mapValues { $0.base64EncodedString() }
    guard let data = try? JSONSerialization.data(withJSONObject: encoded, options: [.prettyPrinted]) else {
      return
    }
    try? data.write(to: bookmarkStoreUrl(), options: .atomic)
  }
}
