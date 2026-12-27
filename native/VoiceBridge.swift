import AVFoundation
import PDFKit
import CoreText
import CoreGraphics
import Speech
#if os(iOS)
import Flutter
import UIKit
#else
import FlutterMacOS
import AppKit
#endif

// Flutter handlers and delegate state are confined to the main thread.
final class VoiceBridge: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
  private let channel: FlutterMethodChannel
  private let files: FlutterMethodChannel
  private let app: FlutterMethodChannel
  private let engine = AVAudioEngine()
  private let synth = AVSpeechSynthesizer()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?
  private var activeId: Int?
  private var pendingListen: FlutterResult?
  private var tapInstalled = false
  private var spoken: AVSpeechUtterance?
  private var speechResult: FlutterResult?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "mwapi/voice", binaryMessenger: messenger)
    files = FlutterMethodChannel(name: "mwapi/files", binaryMessenger: messenger)
    app = FlutterMethodChannel(name: "mwapi/app", binaryMessenger: messenger)
    super.init()
    synth.delegate = self
    app.setMethodCallHandler { call, result in
      guard call.method == "version" else { result(FlutterMethodNotImplemented); return }
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
      let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
      result(build.isEmpty ? version : "\(version) (\(build))")
    }
    files.setMethodCallHandler { call, result in
      if call.method == "generatePdf" {
        guard let raw = call.arguments as? [[String: Any]] else {
          result(FlutterError(code: "pdf", message: "Invalid document content.", details: nil)); return
        }
        let blocks = raw.compactMap { block -> PDFBlock? in
          guard let text = block["text"] as? String else { return nil }
          return PDFBlock(text: text, heading: block["heading"] as? Bool ?? false)
        }
        guard !blocks.isEmpty, blocks.reduce(0, { $0 + $1.text.utf16.count }) <= 160_000 else {
          result(FlutterError(code: "pdf", message: "Invalid document content.", details: nil)); return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let data = Self.generatePdf(blocks)
          DispatchQueue.main.async {
            if let data { result(FlutterStandardTypedData(bytes: data)) }
            else { result(FlutterError(code: "pdf", message: "PDF generation failed or exceeded its limits.", details: nil)) }
          }
        }
      } else if call.method == "renderOcrPages" {
        guard let bytes = call.arguments as? FlutterStandardTypedData, bytes.data.count <= 10 * 1024 * 1024 else { result(nil); return }
        let data = bytes.data
        DispatchQueue.global(qos: .userInitiated).async {
          let response = Self.renderOcrPages(data)
          DispatchQueue.main.async { result(response) }
        }
      } else if call.method == "extractPdfText" {
        guard let bytes = call.arguments as? FlutterStandardTypedData, bytes.data.count <= 10 * 1024 * 1024 else { result(nil); return }
        let data = bytes.data
        DispatchQueue.global(qos: .userInitiated).async {
          let response = Self.extractPdfText(data)
          DispatchQueue.main.async { result(response) }
        }
      } else { result(FlutterMethodNotImplemented) }
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "listen":
        guard let id = args["id"] as? Int else { result(FlutterError(code: "voice", message: "voice.invalidVoiceRequest", details: nil)); return }
        self.listen(id: id, language: args["language"] as? String ?? "ar-SY", result: result)
      case "stopListening": self.finishAudio(); result(nil)
      case "cancelListening": self.cancelListening(); result(nil)
      case "speak": self.speak(text: args["text"] as? String ?? "", language: args["language"] as? String ?? "ar", result: result)
      case "stopSpeaking": self.stopSpeaking(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private struct PDFBlock: Sendable {
    let text: String
    let heading: Bool
  }

  private static func generatePdf(_ blocks: [PDFBlock]) -> Data? {
    let attributed = NSMutableAttributedString(string: "")
    for block in blocks {
      let font = CTFontCreateWithName((block.heading ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, block.heading ? 19 : 12, nil)
      let color = block.heading ? CGColor(red: 0.06, green: 0.46, blue: 0.43, alpha: 1) : CGColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1)
      attributed.append(NSAttributedString(string: block.text + "\n\n", attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
      ]))
    }
    let data = NSMutableData()
    var page = CGRect(x: 0, y: 0, width: 595, height: 842)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let pdf = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
    let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
    let path = CGPath(rect: page.insetBy(dx: 42, dy: 42), transform: nil)
    var offset = 0
    var pages = 0
    while offset < attributed.length && pages < 40 {
      let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
      let visible = CTFrameGetVisibleStringRange(frame)
      guard visible.length > 0 else { pdf.closePDF(); return nil }
      pdf.beginPDFPage(nil)
      pdf.textMatrix = .identity
      CTFrameDraw(frame, pdf)
      pdf.endPDFPage()
      offset += visible.length
      pages += 1
    }
    pdf.closePDF()
    guard offset == attributed.length, data.length <= 5 * 1024 * 1024 else { return nil }
    return data as Data
  }

  private static func renderOcrPages(_ data: Data) -> [String: Any]? {
    guard let document = PDFDocument(data: data), !document.isLocked else { return nil }
    var pages: [FlutterStandardTypedData] = []
    for index in 0..<min(document.pageCount, 6) {
      guard let page = document.page(at: index) else { return nil }
      let bounds = page.bounds(for: .mediaBox)
      guard bounds.width > 0, bounds.height > 0 else { return nil }
      let scale = 1700 / max(bounds.width, bounds.height)
      let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
      let image = page.thumbnail(of: size, for: .mediaBox)
      #if os(iOS)
      guard let jpeg = image.jpegData(compressionQuality: 0.88) else { return nil }
      #else
      guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
            let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else { return nil }
      #endif
      pages.append(FlutterStandardTypedData(bytes: jpeg))
    }
    return ["pages": pages, "total": document.pageCount]
  }

  private static func extractPdfText(_ data: Data) -> [String: Any]? {
    guard let document = PDFDocument(data: data), !document.isLocked else { return nil }
    var pages: [String] = []
    var total = 0
    for index in 0..<min(document.pageCount, 300) {
      let text = document.page(at: index)?.string ?? ""
      total += text.utf16.count
      if total > 500_000 { break }
      pages.append(text)
    }
    return ["pages": pages, "complete": pages.count == document.pageCount]
  }

  private func listen(id: Int, language: String, result: @escaping FlutterResult) {
    cancelListening()
    activeId = id
    pendingListen = result
    SFSpeechRecognizer.requestAuthorization { [weak self] status in
      DispatchQueue.main.async {
        guard let self, self.activeId == id else { return }
        guard status == .authorized else {
          self.failStart(message: "voice.allowTheAppToUseSpeechRecognition")
          return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
          DispatchQueue.main.async {
            guard let self, self.activeId == id else { return }
            guard allowed else { self.failStart(message: "voice.allowTheAppToUseTheMicrophone"); return }
            self.startRecognition(id: id, language: language)
          }
        }
      }
    }
  }

  private func failStart(message: String) {
    let result = pendingListen
    pendingListen = nil
    cancelListening()
    result?(FlutterError(code: "voice", message: message, details: nil))
  }

  private func startRecognition(id: Int, language: String) {
    let fallback = language.hasPrefix("ar") ? "ar-SA" : "en-US"
    let candidates = [language, fallback]
    guard let recognizer = candidates.compactMap({ SFSpeechRecognizer(locale: Locale(identifier: $0)) }).first(where: { $0.isAvailable }) else {
      failStart(message: "voice.speechRecognitionIsUnavailableForThisLanguage"); return
    }
    self.recognizer = recognizer
    do {
      #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
      try session.setActive(true)
      #endif
      let request = SFSpeechAudioBufferRecognitionRequest()
      request.shouldReportPartialResults = true
      self.request = request
      let input = engine.inputNode
      let format = input.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else {
        failStart(message: "voice.microphoneUnavailable"); return
      }
      input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
      tapInstalled = true
      engine.prepare()
      try engine.start()
      task = recognizer.recognitionTask(with: request) { [weak self] output, error in
        DispatchQueue.main.async {
          guard let self, self.activeId == id else { return }
          if let output {
            let text = output.bestTranscription.formattedString
            if output.isFinal {
              self.cancelListening()
              self.channel.invokeMethod("final", arguments: ["id": id, "text": text])
            } else { self.channel.invokeMethod("partial", arguments: ["id": id, "text": text]) }
          } else if error != nil {
            self.cancelListening()
            self.channel.invokeMethod("speechError", arguments: ["id": id, "message": "voice.couldNotRecogniseSpeechCheckConnectionAnd"])
          }
        }
      }
      pendingListen?(true)
      pendingListen = nil
    } catch { failStart(message: "voice.couldNotStartTheMicrophone") }
  }

  private func finishAudio() {
    engine.stop()
    if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
    request?.endAudio()
  }

  private func cancelListening() {
    pendingListen?(false)
    pendingListen = nil
    activeId = nil
    finishAudio()
    task?.cancel()
    task = nil
    recognizer = nil
    request = nil
    #if os(iOS)
    if spoken == nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    #endif
  }

  private func speak(text: String, language: String, result: @escaping FlutterResult) {
    stopSpeaking()
    if text.isEmpty { result(true); return }
    guard let voice = AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: language.hasPrefix("ar") ? "ar-SA" : "en-US") else {
      result(FlutterError(code: "language", message: "voice.voiceIsUnavailableForThisLanguage", details: nil)); return
    }
    #if os(iOS)
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback)
      try AVAudioSession.sharedInstance().setActive(true)
    } catch { result(FlutterError(code: "audio", message: "voice.couldNotPlayAudio", details: nil)); return }
    #endif
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = voice
    speechResult = result
    spoken = utterance
    synth.speak(utterance)
  }

  private func stopSpeaking() {
    speechResult?(false)
    speechResult = nil
    spoken = nil
    synth.stopSpeaking(at: .immediate)
    #if os(iOS)
    if activeId == nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    #endif
  }

  private func finishSpeech(_ utterance: AVSpeechUtterance, success: Bool) {
    guard spoken === utterance else { return }
    speechResult?(success)
    speechResult = nil
    spoken = nil
    #if os(iOS)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    #endif
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { DispatchQueue.main.async { [weak self] in self?.finishSpeech(utterance, success: true) } }
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { DispatchQueue.main.async { [weak self] in self?.finishSpeech(utterance, success: false) } }
}
