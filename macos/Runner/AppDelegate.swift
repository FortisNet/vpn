import Cocoa
import UserNotifications
import DeviceCheck
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if !hasVisibleWindows {
      mainFlutterWindow?.makeKeyAndOrderFront(nil)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    guard let controller = mainFlutterWindow?.contentViewController as? FlutterViewController else { return }
    let messenger = controller.engine.binaryMessenger
    let integrity = FlutterMethodChannel(name: "io.fortisnet.vpn/integrity", binaryMessenger: messenger)
    integrity.setMethodCallHandler { call, result in
      guard call.method == "evidence", DCDevice.current.isSupported else {
        result(FlutterError(code: "unavailable", message: "Device verification unavailable", details: nil))
        return
      }
      DCDevice.current.generateToken { data, _ in
        DispatchQueue.main.async { result(data?.base64EncodedString()) }
      }
    }
    let notifications = FlutterMethodChannel(name: "io.fortisnet.vpn/notifications", binaryMessenger: messenger)
    notifications.setMethodCallHandler { [weak self] call, result in
      guard call.method == "token", let self else { result(FlutterMethodNotImplemented); return }
      guard self.pending == nil else { result(FlutterError(code:"busy", message:nil, details:nil)); return }
      self.pending = result
      let center = UNUserNotificationCenter.current()
      let register: (Bool) -> Void = { allowed in
        DispatchQueue.main.async {
          if allowed { NSApplication.shared.registerForRemoteNotifications() }
          else { self.complete(nil) }
        }
      }
      if call.arguments as? Bool == true {
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in register(granted) }
      } else {
        center.getNotificationSettings { register($0.authorizationStatus == .authorized) }
      }
    }
  }

  private var pending: FlutterResult?
  private func complete(_ value: Any?) {
    let callback = pending
    pending = nil
    callback?(value)
  }
  override func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: token)
    complete(token.map { String(format: "%02x", $0) }.joined())
  }
  override func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
    complete(FlutterError(code: "token", message: "Push unavailable", details: nil))
  }
}
