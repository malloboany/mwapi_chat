import Flutter
import UIKit
import UserNotifications
import FirebaseCore
import FirebaseAnalytics
import FirebaseCrashlytics
import FirebaseMessaging

/// Uses the same platform channel as the Android Firebase integration.
final class FirebaseBridge: NSObject, UNUserNotificationCenterDelegate, MessagingDelegate {
  private var channel: FlutterMethodChannel?
  private var registrationFailed = false
  private var configured: Bool { FirebaseApp.app() != nil }
  private let events: Set<String> = [
    "chat_sent", "chat_completed", "chat_failed", "chat_branched",
    "assistant_started", "mcp_tool_used", "model_fallback", "firebase_test"
  ]

  func configure() {
    // Source builds without the locally supplied config still open normally.
    guard let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
          let options = FirebaseOptions(contentsOfFile: path),
          options.bundleID == Bundle.main.bundleIdentifier else { return }
    if !configured {
      FirebaseApp.configure(options: options)
    }
    Analytics.setAnalyticsCollectionEnabled(true)
    Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
    Messaging.messaging().delegate = self
    Messaging.messaging().isAutoInitEnabled = true
    UNUserNotificationCenter.current().delegate = self
  }

  func register(messenger: FlutterBinaryMessenger) {
    if configured { UNUserNotificationCenter.current().delegate = self }
    let channel = FlutterMethodChannel(name: "mwapi/firebase", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      if call.method == "status" {
        self.notificationStatus(result: result)
        return
      }
      guard self.configured else { result(nil); return }
      switch call.method {
      case "event":
        if let name = call.arguments as? String, self.events.contains(name) {
          Analytics.logEvent(name, parameters: nil)
        }
        result(nil)
      case "testTelemetry":
        Analytics.logEvent("firebase_test", parameters: nil)
        Crashlytics.crashlytics().record(error: NSError(
          domain: "MWAPI Firebase verification", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "Manual Firebase verification"]
        ))
        result(true)
      case "nonfatal":
        self.recordDartError(call.arguments)
        result(true)
      case "initialNotificationPermission", "notificationPermission":
        self.requestNotifications(initial: call.method == "initialNotificationPermission", result: result)
      case "token":
        guard Messaging.messaging().apnsToken != nil else {
          result(FlutterError(code: "fcm", message: "APNs registration is not ready.", details: nil))
          return
        }
        Messaging.messaging().token { token, error in
          DispatchQueue.main.async {
            if error != nil {
              result(FlutterError(code: "fcm", message: "FCM token unavailable.", details: nil))
            } else {
              result(token)
            }
          }
        }
      case "testNotification":
        self.testNotification(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func notificationStatus(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      DispatchQueue.main.async {
        guard let self else { result(nil); return }
        let ready = self.configured
        result([
          "configured": ready,
          "permissionRequired": true,
          "notifications": self.notificationsAllowed(settings.authorizationStatus),
          "apns": ready && Messaging.messaging().apnsToken != nil,
          "apnsFailed": self.registrationFailed
        ])
      }
    }
  }

  private func notificationsAllowed(_ status: UNAuthorizationStatus) -> Bool {
    status == .authorized || status == .provisional || status == .ephemeral
  }

  private func requestNotifications(initial: Bool, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { [weak self] settings in
      DispatchQueue.main.async {
        guard let self else { result(false); return }
        if self.notificationsAllowed(settings.authorizationStatus) {
          UIApplication.shared.registerForRemoteNotifications()
          result(true)
        } else if settings.authorizationStatus == .notDetermined {
          center.requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
            DispatchQueue.main.async {
              if granted { UIApplication.shared.registerForRemoteNotifications() }
              result(granted)
            }
          }
        } else if !initial, let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url) { opened in result(opened) }
        } else {
          result(false)
        }
      }
    }
  }

  func registeredForRemoteNotifications(_ token: Data) {
    guard configured else { return }
    registrationFailed = false
    // Swizzling is disabled in Info.plist. Firebase must receive the APNs token.
    Messaging.messaging().apnsToken = token
  }

  func failedRemoteNotificationRegistration() {
    registrationFailed = true
  }

  func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
    // The latest token is requested on demand from Settings. Never log tokens.
  }

  func receivedRemoteMessage(_ userInfo: [AnyHashable: Any]) {
    if configured && userInfo["gcm.message_id"] != nil {
      _ = Messaging.messaging().appDidReceiveMessage(userInfo)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    receivedRemoteMessage(notification.request.content.userInfo)
    completionHandler([.banner, .list, .sound, .badge])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    receivedRemoteMessage(response.notification.request.content.userInfo)
    completionHandler()
  }

  private func testNotification(result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { [weak self] settings in
      guard let self, self.notificationsAllowed(settings.authorizationStatus) else {
        DispatchQueue.main.async { result(false) }
        return
      }
      let content = UNMutableNotificationContent()
      content.title = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MWAPI Chat"
      content.body = Bundle.main.localizedString(
        forKey: "MWAPIFirebaseNotificationTest", value: nil, table: "InfoPlist"
      )
      content.sound = .default
      let request = UNNotificationRequest(
        identifier: UUID().uuidString, content: content, trigger: nil
      )
      center.add(request) { error in
        DispatchQueue.main.async { result(error == nil) }
      }
    }
  }

  private func recordDartError(_ arguments: Any?) {
    let data = arguments as? [String: Any] ?? [:]
    let kind = String((data["kind"] as? String ?? "DartError").prefix(100))
      .replacingOccurrences(of: "[^a-zA-Z0-9_]", with: "", options: .regularExpression)
    let frames = (data["frames"] as? [String] ?? []).prefix(40).compactMap { frame -> StackFrame? in
      let symbol = String(frame.prefix(180))
      guard symbol.range(of: "^[a-zA-Z0-9_.$<>]+$", options: .regularExpression) != nil else {
        return nil
      }
      return StackFrame(symbol: symbol, file: "Dart", line: 0)
    }
    let exception = ExceptionModel(name: kind.isEmpty ? "DartError" : kind, reason: "Flutter error")
    exception.stackTrace = frames
    Crashlytics.crashlytics().record(exceptionModel: exception)
  }
}
