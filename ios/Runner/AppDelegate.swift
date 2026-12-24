import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var voiceBridge: VoiceBridge?
  private let firebaseBridge = FirebaseBridge()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    firebaseBridge.configure()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MWAPIFirebase") {
      firebaseBridge.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MWAPIWorkspace") {
      WorkspaceBridge.register(registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MWAPIVoice") {
      voiceBridge = VoiceBridge(messenger: registrar.messenger())
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    firebaseBridge.registeredForRemoteNotifications(deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    firebaseBridge.failedRemoteNotificationRegistration()
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  // FlutterAppDelegate normally advertises this selector only for registered
  // plugins. Firebase's native background handler also needs to receive it.
  override func responds(to aSelector: Selector!) -> Bool {
    if aSelector == #selector(UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:)) {
      return true
    }
    return super.responds(to: aSelector)
  }

  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    firebaseBridge.receivedRemoteMessage(userInfo)
    let selector = #selector(UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:))
    if userInfo["gcm.message_id"] == nil && super.responds(to: selector) {
      super.application(application, didReceiveRemoteNotification: userInfo, fetchCompletionHandler: completionHandler)
    } else {
      completionHandler(.noData)
    }
  }
}
