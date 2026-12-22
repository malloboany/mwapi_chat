import AVFoundation
import PDFKit
import Speech
#if os(iOS)
import Flutter
#else
import FlutterMacOS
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
      guard call.method == "extractPdfText" else { result(FlutterMethodNotImplemented); return }
      guard let bytes = call.arguments as? FlutterStandardTypedData, bytes.data.count <= 10 * 1024 * 1024 else { result(nil); return }
      let data = bytes.data
      DispatchQueue.global(qos: .userInitiated).async {
        let response = Self.extractPdfText(data)
        DispatchQueue.main.async { result(response) }
      }
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "listen":
        guard let id = args["id"] as? Int else { result(FlutterError(code: "voice", message: "طلب الصوت غير صالح.", details: nil)); return }
        self.listen(id: id, language: args["language"] as? String ?? "ar-SY", result: result)
      case "stopListening": self.finishAudio(); result(nil)
      case "cancelListening": self.cancelListening(); result(nil)
      case "speak": self.speak(text: args["text"] as? String ?? "", language: args["language"] as? String ?? "ar", result: result)
      case "stopSpeaking": self.stopSpeaking(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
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
          self.failStart(message: "اسمح للتطبيق باستخدام التعرف على الكلام.")
          return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
          DispatchQueue.main.async {
            guard let self, self.activeId == id else { return }
            guard allowed else { self.failStart(message: "اسمح للتطبيق باستخدام الميكروفون."); return }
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
      failStart(message: "التعرف على الكلام غير متاح لهذه اللغة."); return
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
        failStart(message: "الميكروفون غير متاح."); return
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
            self.channel.invokeMethod("speechError", arguments: ["id": id, "message": "تعذّر التعرف على الكلام. تحقق من الاتصال وإعدادات اللغة."])
          }
        }
      }
      pendingListen?(true)
      pendingListen = nil
    } catch { failStart(message: "تعذّر تشغيل الميكروفون.") }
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
      result(FlutterError(code: "language", message: "الصوت لهذه اللغة غير متاح.", details: nil)); return
    }
    #if os(iOS)
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback)
      try AVAudioSession.sharedInstance().setActive(true)
    } catch { result(FlutterError(code: "audio", message: "تعذّر تشغيل الصوت.", details: nil)); return }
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
