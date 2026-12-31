import Flutter
import ImageIO
import UIKit
import Vision

/// Native iOS / iPadOS offline OCR bridge backed by Apple's `Vision.framework`
/// (`VNRecognizeTextRequest`).
final class AppleVisionOcrHandler {
  static let channelName = "dev.folioagent.app/ocr"

  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "dev.agapa.folioagent.ios_vision_ocr", qos: .userInitiated)

  init(messenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    self.channel.setMethodCallHandler(handle)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getStatus":
      queue.async {
        let langs = Self.supportedLanguageMaps()
        DispatchQueue.main.async {
          result([
            "isAvailable": true,
            "engineName": "iOS Vision OCR",
            "statusMessage": "Ready offline via Apple Vision (\(langs.count) languages)",
            "availableLanguages": langs,
          ])
        }
      }
    case "getAvailableLanguages":
      queue.async {
        let langs = Self.supportedLanguageMaps()
        DispatchQueue.main.async {
          result(langs)
        }
      }
    case "recognize":
      guard let args = call.arguments as? [String: Any],
            let typedData = args["imageBytes"] as? FlutterStandardTypedData
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing imageBytes for Apple Vision OCR.", details: nil))
        return
      }
      let languages = (args["languages"] as? [String]) ?? ["en-US"]
      let data = typedData.data
      queue.async {
        self.runRecognition(imageData: data, languages: languages, result: result)
      }
    case "dispose":
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func runRecognition(imageData: Data, languages: [String], result: @escaping FlutterResult) {
    guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
      DispatchQueue.main.async {
        result(FlutterError(code: "DECODE_ERROR", message: "Could not decode image bytes for Vision OCR.", details: nil))
      }
      return
    }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    if !languages.isEmpty {
      let supported = Set(Self.supportedRecognitionLanguageTags())
      let filtered = languages.filter { supported.contains($0) }
      if !filtered.isEmpty {
        request.recognitionLanguages = filtered
      } else if #available(iOS 16.0, *) {
        request.automaticallyDetectsLanguage = true
      }
    } else if #available(iOS 16.0, *) {
      request.automaticallyDetectsLanguage = true
    }

    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    do {
      try handler.perform([request])
    } catch {
      DispatchQueue.main.async {
        result(FlutterError(code: "VISION_ERROR", message: error.localizedDescription, details: nil))
      }
      return
    }

    let observations = request.results ?? []
    var blocks: [[String: Any]] = []
    var fullTextLines: [String] = []

    for observation in observations {
      guard let candidate = observation.topCandidates(1).first else { continue }
      let lineText = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
      if lineText.isEmpty { continue }

      let lineRect = Self.toTopLeftNormalizedRect(observation.boundingBox)
      var wordBoxes: [[String: Any]] = []

      var searchStart = lineText.startIndex
      for token in lineText.split(whereSeparator: { $0.isWhitespace }) {
        let tokenStr = String(token)
        if let range = lineText.range(of: tokenStr, range: searchStart..<lineText.endIndex) {
          searchStart = range.upperBound
          if let rectObservation = try? candidate.boundingBox(for: range) {
            let wordRect = Self.toTopLeftNormalizedRect(rectObservation.boundingBox)
            wordBoxes.append([
              "text": tokenStr,
              "x": wordRect["x"] ?? 0.0,
              "y": wordRect["y"] ?? 0.0,
              "width": wordRect["width"] ?? 0.0,
              "height": wordRect["height"] ?? 0.0,
              "confidence": Double(candidate.confidence),
            ])
          }
        }
      }

      blocks.append([
        "text": lineText,
        "bbox": lineRect,
        "words": wordBoxes,
      ])
      fullTextLines.append(lineText)
    }

    let payload: [String: Any] = [
      "fullText": fullTextLines.joined(separator: "\n"),
      "blocks": blocks,
      "imageWidth": cgImage.width,
      "imageHeight": cgImage.height,
      "languageCode": languages.first ?? "en-US",
      "engineName": "iOS Vision OCR",
    ]
    DispatchQueue.main.async {
      result(payload)
    }
  }

  /// Converts Vision's bottom-left normalized CGRect (`0..1`) to FolioAgent's
  /// top-left normalized bounding box map (`x`, `y`, `width`, `height`).
  private static func toTopLeftNormalizedRect(_ box: CGRect) -> [String: Double] {
    let x = max(0.0, min(1.0, Double(box.origin.x)))
    let w = max(0.0, min(1.0 - x, Double(box.size.width)))
    let h = max(0.0, min(1.0, Double(box.size.height)))
    let y = max(0.0, min(1.0 - h, 1.0 - Double(box.origin.y) - h))
    return ["x": x, "y": y, "width": w, "height": h]
  }

  private static func supportedRecognitionLanguageTags() -> [String] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    if let langs = try? request.supportedRecognitionLanguages(), !langs.isEmpty {
      return langs
    }
    return ["en-US"]
  }

  private static func supportedLanguageMaps() -> [[String: Any]] {
    let locale = Locale.current
    return supportedRecognitionLanguageTags().map { tag in
      let display = locale.localizedString(forIdentifier: tag) ?? tag
      return [
        "code": tag,
        "displayName": display,
        "isInstalled": true,
        "source": "Apple Vision",
      ]
    }
  }
}
