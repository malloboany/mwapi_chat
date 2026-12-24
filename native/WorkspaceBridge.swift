import CryptoKit
import Foundation
import UserNotifications
#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif

enum WorkspaceBridge {
  private static let notificationPrefix = "mwapi.task."
  private static let cryptoQueue = DispatchQueue(label: "dev.mwapi.backup")

  static func register(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "mwapi/backup", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "encrypt" || call.method == "decrypt" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let args = call.arguments as? [String: FlutterStandardTypedData],
              let key = args["key"]?.data, key.count == 32,
              let data = args["data"]?.data, data.count <= 32 * 1024 * 1024 + 28,
              let aad = args["aad"]?.data, aad.count == 8 else {
          result(FlutterError(code: "backup", message: nil, details: nil))
          return
        }
        cryptoQueue.async {
          do {
            let secret = SymmetricKey(data: key)
            let output: Data
            if call.method == "encrypt" {
              guard let combined = try AES.GCM.seal(data, using: secret, authenticating: aad).combined else {
                throw CocoaError(.fileWriteUnknown)
              }
              output = combined
            } else {
              output = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: secret, authenticating: aad)
            }
            DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: output)) }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "backup", message: nil, details: nil))
            }
          }
        }
      }

    FlutterMethodChannel(name: "mwapi/tasks", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        let center = UNUserNotificationCenter.current()
        switch call.method {
        case "permission":
          center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { result(granted) }
          }
        case "schedule":
          guard let args = call.arguments as? [String: Any],
                let id = args["id"] as? Int,
                let times = args["times"] as? [Int], times.count <= 4 else {
            result(FlutterError(code: "tasks", message: nil, details: nil))
            return
          }
          let identifiers = (0..<4).map { "\(notificationPrefix)\(id).\($0)" }
          center.removePendingNotificationRequests(withIdentifiers: identifiers)
          let title = args["title"] as? String ?? "MWAPI Chat"
          let body = args["body"] as? String ?? ""
          Task { @MainActor in
            do {
              for (index, time) in times.enumerated() {
                let seconds = Date(timeIntervalSince1970: Double(time) / 1_000).timeIntervalSinceNow
                guard seconds > 0 else { continue }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
                try await center.add(UNNotificationRequest(identifier: identifiers[index], content: content, trigger: trigger))
              }
              result(nil)
            } catch {
              result(FlutterError(code: "tasks", message: nil, details: nil))
            }
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
  }
}
