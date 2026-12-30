
// Appended only inside the isolated simulator copy. No visible permission
// prompt and no change to the preferences of a developer's installed app.
#if targetEnvironment(simulator)
import UserNotifications

struct SessionAlertLab {
  @Test @MainActor func provisionalLocalAlerts() async throws {
    let center = UNUserNotificationCenter.current()
    let authorized = try await center.requestAuthorization(options: [.alert, .provisional])
    try #require(authorized)
    let ids = Set(SessionAlert.allCases.map { $0.id })
    func pending() async -> Set<String> {
      Set(await center.pendingNotificationRequests().map { $0.identifier }).intersection(ids)
    }
    func check(_ expected: Set<String>) async throws {
      for _ in 0..<30 {
        if await pending() == expected { return }
        try await Task.sleep(nanoseconds: 100_000_000)
      }
      let observed = await pending()
      #expect(observed == expected)
    }

    SessionAlerts.clear()
    defer { SessionAlerts.clear() }
    #expect(SessionAlerts.preferences(allowed: true) == [
      "allowed": true, "warning": true, "expiry": true, "ready": false
    ])
    SessionAlerts.sync(["window": 700, "left": 180000, "next": 600000])
    let current = FreeEnd(window: 700, due: FreeEnd.now + 180)
    SessionAlerts.connected(current)
    try await check([SessionAlert.warning.id, SessionAlert.expiry.id])
    SessionAlerts.set(["ready": true])
    SessionAlerts.connected(current)
    try await check(ids)
    SessionAlerts.disconnect()
    try await check([SessionAlert.ready.id])
    SessionAlerts.connected(FreeEnd(window: 700, due: FreeEnd.now + 45))
    try await check([SessionAlert.expiry.id, SessionAlert.ready.id])
    SessionAlerts.set(["expiry": false])
    try await check([SessionAlert.ready.id])
    SessionAlerts.clear()
    try await check([])
  }
}
#endif
