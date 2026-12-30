import Flutter
import UIKit
import UserNotifications
import DeviceCheck

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    let local = SessionAlert.allCases.contains { $0.id == notification.request.identifier }
    if local { completionHandler([.banner, .list, .sound]) }
    else { super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler) }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let integrity = FlutterMethodChannel(name: "io.fortisnet.vpn/integrity", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    integrity.setMethodCallHandler { call, result in
      guard call.method == "evidence", DCDevice.current.isSupported else {
        result(FlutterError(code: "unavailable", message: "Device verification unavailable", details: nil))
        return
      }
      DCDevice.current.generateToken { data, _ in
        DispatchQueue.main.async { result(data?.base64EncodedString()) }
      }
    }
    let sessions = FlutterMethodChannel(name: "io.fortisnet.vpn/session-alerts", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    sessions.setMethodCallHandler { call, result in
      let center = UNUserNotificationCenter.current()
      let reply = {
        center.getNotificationSettings { settings in
          let allowed = [.authorized, .provisional].contains(settings.authorizationStatus)
          DispatchQueue.main.async { result(SessionAlerts.preferences(allowed: allowed)) }
        }
      }
      switch call.method {
      case "settings": break
      case "set": SessionAlerts.set(call.arguments as? [String: Bool] ?? [:])
      case "sync": SessionAlerts.sync(call.arguments as? [String: NSNumber] ?? [:])
      case "clear": SessionAlerts.clear()
      case "request":
        if SessionAlerts.shouldAsk(once: call.arguments as? Bool == true) {
          center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async {
              if granted { SessionAlerts.schedule() }
              reply()
            }
          }
          return
        }
      default: result(FlutterMethodNotImplemented); return
      }
      reply()
    }
    let notifications = FlutterMethodChannel(name: "io.fortisnet.vpn/notifications", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    notifications.setMethodCallHandler { [weak self] call, result in
      guard call.method == "token", let self else { result(FlutterMethodNotImplemented); return }
      guard self.pending == nil else { result(FlutterError(code:"busy", message:nil, details:nil)); return }
      self.pending = result
      let center = UNUserNotificationCenter.current()
      let register: (Bool) -> Void = { allowed in
        DispatchQueue.main.async {
          if allowed { UIApplication.shared.registerForRemoteNotifications() }
          else { self.complete(nil) }
        }
      }
      if call.arguments as? Bool == true {
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in register(granted) }
      } else {
        center.getNotificationSettings { register($0.authorizationStatus == .authorized) }
      }
    }
    TunnelManager.register(on: engineBridge.applicationRegistrar.messenger())
  }

  private var pending: FlutterResult?
  private func complete(_ value: Any?) {
    let callback = pending
    pending = nil
    callback?(value)
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: token)
    complete(token.map { String(format: "%02x", $0) }.joined())
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
    complete(FlutterError(code: "token", message: "Push unavailable", details: nil))
  }
}
