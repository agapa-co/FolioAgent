import Cocoa
import Darwin
import FlutterMacOS
import UniformTypeIdentifiers

/// Native macOS security-scoped bookmark & POSIX file-descriptor filesystem bridge
/// (`dev.folioagent.app/apple_bookmarks`).
///
/// Persists app-scoped security bookmarks (`URL.bookmarkData(options:.withSecurityScope)`)
/// inside `<ApplicationSupport>/dev.agapa.folioagent/apple_security_bookmarks.json`,
/// automatically refreshes stale bookmarks, and hands detached read-only POSIX file
/// descriptors directly to `libfolio_rust` (`folio_fs` / `folio_extract`).
final class AppleBookmarkFileSystemHandler {
  static let channelName = "dev.folioagent.app/apple_bookmarks"

  private struct OpenFdLease {
    let fd: Int32
    let scopedUrl: URL?
  }

  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private let ioQueue = DispatchQueue(label: "dev.agapa.folioagent.bookmarks_io", qos: .userInitiated)
  private let lock = NSLock()
  private var bookmarks: [String: Data] = [:]
  private var openFdLeases: [String: OpenFdLease] = [:]

  init(messenger: FlutterBinaryMessenger, window: NSWindow?) {
    self.window = window
    self.channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    self.bookmarks = Self.loadPersistedBookmarks()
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
      pickFoldersOnMain(allowMultiple: false, args: args) { picked in
        result(picked.first)
      }
    case "pickFolders":
      pickFoldersOnMain(allowMultiple: true, args: args, completion: result)
    case "pickFiles":
      pickFilesOnMain(args: args, completion: result)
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
    case "revealInFinder":
      DispatchQueue.main.async {
        self.revealInFinder(args: args, result: result)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Pickers

  private func pickFoldersOnMain(allowMultiple: Bool, args: [String: Any], completion: @escaping ([[String: Any]]) -> Void) {
    DispatchQueue.main.async {
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      panel.allowsMultipleSelection = allowMultiple
      panel.resolvesAliases = true
      if let title = args["dialogTitle"] as? String, !title.isEmpty {
        panel.message = title
        panel.prompt = "Select"
      }
      if let initialPath = args["initialPath"] as? String, !initialPath.isEmpty {
        panel.directoryURL = URL(fileURLWithPath: initialPath)
      }

      let finish: (NSApplication.ModalResponse) -> Void = { response in
        guard response == .OK else {
          completion([])
          return
        }
        var picked: [[String: Any]] = []
        for url in panel.urls {
          self.storeSecurityScopedBookmark(for: url)
          picked.append([
            "path": url.path,
            "displayName": url.lastPathComponent,
          ])
        }
        completion(picked)
      }

      if let window = self.window {
        panel.beginSheetModal(for: window, completionHandler: finish)
      } else {
        finish(panel.runModal())
      }
    }
  }

  private func pickFilesOnMain(args: [String: Any], completion: @escaping FlutterResult) {
    DispatchQueue.main.async {
      let panel = NSOpenPanel()
      panel.canChooseDirectories = false
      panel.canChooseFiles = true
      panel.allowsMultipleSelection = (args["allowMultiple"] as? Bool) ?? false
      panel.resolvesAliases = true
      if let title = args["dialogTitle"] as? String, !title.isEmpty {
        panel.message = title
      }
      let extensions = (args["extensions"] as? [String]) ?? []
      if !extensions.isEmpty {
        let types = extensions.compactMap { UTType(filenameExtension: $0.lowercased()) }
        if !types.isEmpty {
          panel.allowedContentTypes = types
        }
      }

      let finish: (NSApplication.ModalResponse) -> Void = { response in
        guard response == .OK else {
          completion([])
          return
        }
        var picked: [[String: Any]] = []
        for url in panel.urls {
          self.storeSecurityScopedBookmark(for: url)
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
          picked.append(entry)
        }
        completion(picked)
      }

      if let window = self.window {
        panel.beginSheetModal(for: window, completionHandler: finish)
      } else {
        finish(panel.runModal())
      }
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
    // Check prefix match for nested files inside a bookmarked root directory.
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
      options: [.withSecurityScope],
      relativeTo: nil,
      bookmarkDataIsStale: &isStale
    ) else {
      return nil
    }
    if isStale {
      let started = url.startAccessingSecurityScopedResource()
      if let refreshed = try? url.bookmarkData(
        options: [.withSecurityScope],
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
    guard let data = try? url.bookmarkData(
      options: [.withSecurityScope],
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
  /// ownership of the returned `fd` transfers directly to `libfolio_rust` (`File::from_raw_fd`).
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
    let ok = withSecurityScope(args: args) { url in
      NSWorkspace.shared.open(url)
    }
    if ok {
      result(nil)
    } else {
      result(FlutterError(code: "OPEN_ERROR", message: "macOS could not open the selected document.", details: nil))
    }
  }

  private func revealInFinder(args: [String: Any], result: @escaping FlutterResult) {
    withSecurityScope(args: args) { url in
      NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    result(nil)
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
