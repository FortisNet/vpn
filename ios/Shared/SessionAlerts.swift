import Foundation
import UserNotifications

enum SessionAlert: String, CaseIterable {
  case warning, expiry, ready
  var id: String { "fortis.free." + rawValue }

  func delay(active: Bool, left: Double, next: Double) -> Double? {
    let delay: Double
    switch self {
    case .warning: delay = active ? left - 120 : 0
    case .expiry: delay = active ? left : 0
    case .ready: delay = next
    }
    return delay > 0 && delay.isFinite ? delay : nil
  }

  func message(polish: Bool) -> String {
    switch self {
    case .warning: return polish ? "Bezpłatna sesja VPN skończy się za 2 minuty." : "Your free VPN session ends in 2 minutes."
    case .expiry: return polish ? "Bezpłatna sesja VPN dobiegła końca." : "Your free VPN session has ended."
    case .ready: return polish ? "Możesz ponownie skorzystać z VPN. Otwórz aplikację." : "Your next free window is here. Open Fortis VPN to connect."
    }
  }
}

/// Requests belong to the OS. The packet provider need not survive long
/// enough to issue a notification after removing the route.
enum SessionAlerts {
  static func cancel(_ kinds: [SessionAlert], delivered: Bool = false) {
    let center = UNUserNotificationCenter.current()
    let ids = kinds.map { $0.id }
    center.removePendingNotificationRequests(withIdentifiers: ids)
    if delivered { center.removeDeliveredNotifications(withIdentifiers: ids) }
  }

  // Only the containing app owns preferences and scheduling. The provider
  // can remove stale requests on a user stop or a paid replacement.
  private static let defaults = UserDefaults.standard
  private static let prefix = "fortis.free."
  private static func enabled(_ kind: SessionAlert) -> Bool {
    defaults.object(forKey: kind.id) as? Bool ?? (kind != .ready)
  }

  static func preferences(allowed: Bool) -> [String: Bool] {
    var result = ["allowed": allowed]
    for kind in SessionAlert.allCases { result[kind.rawValue] = enabled(kind) }
    return result
  }

  static func shouldAsk(once: Bool) -> Bool {
    if once && (defaults.bool(forKey: prefix + "asked") || !SessionAlert.allCases.contains(where: enabled)) {
      return false
    }
    defaults.set(true, forKey: prefix + "asked")
    return true
  }

  static func clear() {
    for key in ["active", "end", "next", "window"] { defaults.removeObject(forKey: prefix + key) }
    cancel(SessionAlert.allCases, delivered: true)
  }

  static func disconnect() {
    defaults.set(false, forKey: prefix + "active")
    cancel([.warning, .expiry], delivered: true)
  }

  static func connected(_ end: FreeEnd) {
    if defaults.integer(forKey: prefix + "window") != end.window {
      defaults.removeObject(forKey: prefix + "next")
    }
    defaults.set(end.window, forKey: prefix + "window")
    defaults.set(end.due, forKey: prefix + "end")
    defaults.set(true, forKey: prefix + "active")
    schedule()
  }

  static func sync(_ data: [String: NSNumber]) {
    let now = FreeEnd.now
    let window = data["window"]?.int64Value ?? 0
    if defaults.integer(forKey: prefix + "window") != window {
      defaults.set(false, forKey: prefix + "active")
      if window > 0 { cancel(SessionAlert.allCases, delivered: true) }
    }
    defaults.set(window, forKey: prefix + "window")
    defaults.set(now + (data["left"]?.doubleValue ?? 0) / 1000, forKey: prefix + "end")
    defaults.set(now + (data["next"]?.doubleValue ?? 0) / 1000, forKey: prefix + "next")
    schedule()
  }

  static func set(_ values: [String: Bool]) {
    for kind in SessionAlert.allCases {
      if let value = values[kind.rawValue] {
        defaults.set(value, forKey: kind.id)
        if !value { cancel([kind], delivered: true) }
      }
    }
    schedule()
  }

  static func schedule() {
    let active = defaults.bool(forKey: prefix + "active")
    let now = FreeEnd.now
    let left = defaults.double(forKey: prefix + "end") - now
    let next = defaults.double(forKey: prefix + "next") - now
    for kind in SessionAlert.allCases {
      guard enabled(kind), let delay = kind.delay(active: active, left: left, next: next) else {
        cancel([kind])
        continue
      }
      let content = UNMutableNotificationContent()
      content.title = "FortisNet VPN"
      let polish = Locale.preferredLanguages.first?.hasPrefix("pl") == true
      content.body = kind.message(polish: polish)
      if kind == .expiry && next > left {
        let date = Date(timeIntervalSinceNow: next)
        let time = DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short)
        content.body += polish ? " Kolejna sesja od \(time)." : " Next free access at \(time)."
      }
      content.sound = .default
      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
      // Reuse one identifier per event. Renewing a credential in the same
      // window replaces the pending request instead of adding another one.
      UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: kind.id, content: content, trigger: trigger))
    }
  }
}
