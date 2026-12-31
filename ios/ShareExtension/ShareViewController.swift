import UIKit
import UniformTypeIdentifiers

/// Lightweight iOS Share Extension (`dev.agapa.folioagent.ShareExtension`).
///
/// Stages shared files, URLs, or text snippets into the shared App Group inbox
/// container (`group.dev.agapa.folioagent/ShareInbox/`) and hands control to the
/// main FolioAgent app via `folioagent://share` so the user can choose between
/// **Quick Ask AI** and **Save to Folio Inbox**.
final class ShareViewController: UIViewController {
  private static let appGroupId = "group.dev.agapa.folioagent"

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    stageIncomingAttachmentsAndOpenHostApp()
  }

  private func stageIncomingAttachmentsAndOpenHostApp() {
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: Self.appGroupId
    ) else {
      extensionContext?.completeRequest(returningItems: nil)
      return
    }

    let inboxDir = container.appendingPathComponent("ShareInbox", isDirectory: true)
    try? FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)

    let extensionItems = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let group = DispatchGroup()
    let lock = NSLock()
    var stagedItems: [[String: Any]] = []

    for extItem in extensionItems {
      for provider in extItem.attachments ?? [] {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
          group.enter()
          provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            defer { group.leave() }
            guard let url = item as? URL else { return }
            let dest = inboxDir.appendingPathComponent("\(Int(Date().timeIntervalSince1970))_\(url.lastPathComponent)")
            try? FileManager.default.copyItem(at: url, to: dest)
            let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int) ?? 0
            lock.lock()
            stagedItems.append([
              "fileName": url.lastPathComponent,
              "mimeType": UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
              "stagedFilePath": dest.path,
              "byteSize": size,
            ])
            lock.unlock()
          }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
          group.enter()
          provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
            defer { group.leave() }
            guard let url = item as? URL else { return }
            lock.lock()
            stagedItems.append([
              "fileName": (url.host ?? "shared_link") + ".md",
              "mimeType": "text/plain",
              "sourceUrl": url.absoluteString,
              "textContent": url.absoluteString,
            ])
            lock.unlock()
          }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
          group.enter()
          provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
            defer { group.leave() }
            guard let text = item as? String, !text.isEmpty else { return }
            lock.lock()
            stagedItems.append([
              "fileName": "shared_note.md",
              "mimeType": "text/plain",
              "textContent": text,
              "byteSize": text.utf8.count,
            ])
            lock.unlock()
          }
        }
      }
    }

    group.notify(queue: .main) { [weak self] in
      guard let self else { return }
      if !stagedItems.isEmpty {
        let payload: [String: Any] = [
          "id": "ios_share_\(UUID().uuidString)",
          "items": stagedItems,
          "receivedAtMs": Int(Date().timeIntervalSince1970 * 1000),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
          let manifestUrl = inboxDir.appendingPathComponent("pending_share.json")
          try? data.write(to: manifestUrl, options: .atomic)
        }
        if let hostUrl = URL(string: "folioagent://share") {
          var responder: UIResponder? = self
          while let r = responder {
            if let app = r as? UIApplication {
              app.open(hostUrl)
              break
            }
            responder = r.next
          }
        }
      }
      self.extensionContext?.completeRequest(returningItems: nil)
    }
  }
}
