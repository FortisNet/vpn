import Cocoa
import FlutterMacOS
import SwiftUI

private func trayIconName(connected: Bool) -> String {
  connected ? "FortisTrayConnected" : "FortisTray"
}

final class FortisMenuBar: NSObject {
  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private let popover = NSPopover()
  private let model = TrayModel()
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?

  init(window: NSWindow, messenger: FlutterBinaryMessenger) {
    self.window = window
    channel = FlutterMethodChannel(name: "io.fortisnet.vpn/tray", binaryMessenger: messenger)
    super.init()

    popover.behavior = .transient
    popover.appearance = NSAppearance(named: .darkAqua)
    popover.contentViewController = NSHostingController(rootView: TrayPanel(
      model: model,
      action: { [weak self] in self?.channel.invokeMethod("quickConnect", arguments: nil) },
      countryAction: { [weak self] code in self?.channel.invokeMethod("connectCountry", arguments: code) },
      toggleCountries: { [weak self] in
        guard let self else { return }
        self.model.showsCountries.toggle()
        self.resize()
      },
      showWindow: { [weak self] in self?.showWindow() },
      quit: { NSApp.terminate(nil) }
    ))
    resize()
    if let button = statusItem.button {
      button.target = self
      button.action = #selector(togglePopover(_:))
      button.setAccessibilityLabel("Fortis VPN")
    }
    updateIcon(connected: false)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "sync", let payload = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented)
        return
      }
      let snapshot = TrayState(payload: payload)
      self?.model.state = snapshot
      if snapshot.countries.isEmpty { self?.model.showsCountries = false }
      self?.updateIcon(connected: snapshot.connected)
      self?.resize()
      result(nil)
    }
  }

  private func resize() {
    let countriesHeight = model.showsCountries ? 220.0 : 0.0
    let errorHeight = model.state.error == nil ? 0.0 : 30.0
    let nodeHeight = model.state.ip == nil ? 0.0 : 26.0
    let chartHeight = model.state.chart == nil ? 0.0 : 204.0
    let height = 140 + countriesHeight + errorHeight + nodeHeight + chartHeight
    if popover.contentSize.height != height {
      popover.contentSize = NSSize(width: 310, height: height)
    }
  }

  private func updateIcon(connected: Bool) {
    statusItem.button?.image = NSImage(named: trayIconName(connected: connected))
    statusItem.button?.toolTip = "Fortis VPN · \(model.state.status)"
  }

  @objc private func togglePopover(_ sender: NSStatusBarButton) {
    if popover.isShown {
      popover.performClose(nil)
    } else {
      show()
    }
  }

  func show() {
    guard let button = statusItem.button, !popover.isShown else { return }
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    popover.contentViewController?.view.window?.makeKey()
  }

  private func showWindow() {
    popover.performClose(nil)
    NSApp.activate(ignoringOtherApps: true)
    window?.deminiaturize(nil)
    window?.makeKeyAndOrderFront(nil)
  }
}

private struct TrayCountry: Identifiable {
  let id: String
  let name: String
  let flag: String

  init?(_ payload: [String: String]) {
    guard let code = payload["code"], let name = payload["name"], let flag = payload["flag"] else {
      return nil
    }
    self.id = code
    self.name = name
    self.flag = flag
  }
}

private struct TrayTraffic {
  let download: String
  let upload: String
  let cpu: String
  let appCpu, appMemory, packetLoss, jitter: String
  let points: [[Double]]

  init?(_ payload: [String: Any]?) {
    guard let payload, let download = payload["download"] as? String,
          let upload = payload["upload"] as? String, let cpu = payload["cpu"] as? String,
          let points = payload["points"] as? [[Double]], points.count <= 121,
          points.allSatisfy({ $0.count == 3 && $0.allSatisfy { (0...1).contains($0) } })
    else { return nil }
    self.download = download
    self.upload = upload
    self.cpu = cpu
    appCpu = payload["appCpu"] as? String ?? "—"
    appMemory = payload["appMemory"] as? String ?? "—"
    packetLoss = payload["packetLoss"] as? String ?? "—"
    jitter = payload["jitter"] as? String ?? "—"
    self.points = points
  }
}

private struct TrayChart: View {
  let traffic: TrayTraffic
  let accent: Color
  let secondary: Color
  private let blue = Color(red: 0.58, green: 0.73, blue: 1)

  private func metric(_ title: String, _ value: String, _ color: Color) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.system(size: 10, weight: .medium)).foregroundColor(color)
      Text(value).font(.system(size: 12, weight: .semibold)).monospacedDigit()
    }
    .lineLimit(1).minimumScaleFactor(0.75)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  var body: some View {
    VStack(spacing: 6) {
      HStack(spacing: 4) {
        metric("↓ Download", traffic.download, accent)
        metric("↑ Upload", traffic.upload, blue)
        metric("Node CPU", traffic.cpu, secondary)
          .help("Percentage of total CPU time spent working across all cores on the VPN server. Idle time and time waiting for disk I/O are excluded from busy time.")
      }
      HStack {
        metric("App CPU", traffic.appCpu, secondary)
          .help("App and tunnel CPU time divided by elapsed time between readings. 100% means one full core. Using several cores can exceed 100%.")
        metric("App memory", traffic.appMemory, secondary)
          .help("The app and tunnel memory footprints added together, divided by 1,048,576 bytes per MiB.")
      }
      HStack {
        metric("Packet loss", traffic.packetLoss, secondary)
        metric("Network jitter", traffic.jitter, secondary)
      }.help("Estimated from VPN gateway heartbeat arrivals")
      if traffic.points.isEmpty {
        Text("Waiting for traffic samples…")
          .font(.caption).foregroundColor(secondary).frame(height: 44)
      } else {
        Canvas { context, size in
          let height = size.height - 6
          for y in [3.0, size.height / 2, size.height - 3] {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(line, with: .color(secondary.opacity(0.18)), lineWidth: 1)
          }
          for (index, color) in [(1, accent), (2, blue)] {
            var path = Path()
            for row in traffic.points {
              let p = CGPoint(x: 3 + row[0] * (size.width - 6), y: 3 + (1 - row[index]) * height)
              if path.isEmpty { path.move(to: p) } else { path.addLine(to: p) }
            }
            context.stroke(path, with: .color(color), lineWidth: 1.6)
            if let p = path.currentPoint {
              let dot = CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)
              context.fill(Path(ellipseIn: dot), with: .color(color))
            }
          }
        }
        .frame(height: 44)
        .accessibilityHidden(true)
      }
      HStack {
        Text("60s ago")
        Spacer()
        Text("Now")
      }.font(.system(size: 10)).foregroundColor(secondary)
    }
    .padding(10)
    .background(Color(red: 0.09, green: 0.15, blue: 0.19))
    .cornerRadius(9)
    .frame(height: 194)
  }
}

private struct TrayState {
  let location: String?
  let ip: String?
  let chart: TrayTraffic?
  let mode: String
  let status: String
  let action: String
  let enabled: Bool
  let connected: Bool
  let countryCode: String?
  let error: String?
  let countries: [TrayCountry]

  init(payload: [String: Any] = [:]) {
    location = payload["location"] as? String
    ip = payload["ip"] as? String
    chart = TrayTraffic(payload["chart"] as? [String: Any])
    mode = payload["mode"] as? String ?? "Offline preview"
    status = payload["status"] as? String ?? "Disconnected"
    action = payload["action"] as? String ?? "Quick connect"
    enabled = payload["enabled"] as? Bool ?? false
    connected = payload["connected"] as? Bool ?? false
    countryCode = payload["countryCode"] as? String
    error = payload["error"] as? String
    countries = (payload["countries"] as? [[String: String]] ?? []).compactMap(TrayCountry.init)
  }
}

private final class TrayModel: ObservableObject {
  @Published var state = TrayState()
  @Published var showsCountries = true
}

private struct TrayPanel: View {
  @ObservedObject var model: TrayModel
  let action: () -> Void
  let countryAction: (String) -> Void
  let toggleCountries: () -> Void
  let showWindow: () -> Void
  let quit: () -> Void

  private let accent = Color(red: 0.51, green: 0.92, blue: 0.87)
  private let secondary = Color(red: 0.63, green: 0.72, blue: 0.77)
  private let line = Color(red: 0.15, green: 0.23, blue: 0.28)
  private let surface = Color(red: 0.09, green: 0.15, blue: 0.19)

  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 9) {
          Image(trayIconName(connected: model.state.connected))
            .foregroundColor(model.state.connected ? accent : Color.orange.opacity(0.82))
            .accessibilityHidden(true)
          Text(model.state.status)
            .font(.system(size: 15, weight: .semibold))
            .accessibilityAddTraits(.updatesFrequently)
          Spacer()
          Text(model.state.mode)
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(secondary)
        }
        if let ip = model.state.ip {
          HStack {
            Text(model.state.location ?? "Gateway").lineLimit(1)
            Spacer()
            Text(ip).monospacedDigit().fixedSize()
          }
          .font(.system(size: 12))
          .foregroundColor(secondary)
          .frame(height: 16)
        }
        if let chart = model.state.chart {
          TrayChart(traffic: chart, accent: accent, secondary: secondary)
        }
        if let error = model.state.error {
          Text(error)
            .font(.system(size: 11))
            .foregroundColor(.orange)
            .lineLimit(2)
            .frame(height: 20)
        }
        HStack(spacing: 7) {
          Button(action: action) {
            Text(model.state.action)
              .font(.system(size: 13, weight: .semibold))
              .frame(maxWidth: .infinity, minHeight: 35)
              .foregroundColor(Color(red: 0.03, green: 0.15, blue: 0.13))
              .background(accent.opacity(model.state.enabled ? 1 : 0.46))
              .cornerRadius(8)
          }
          .buttonStyle(.plain)
          .disabled(!model.state.enabled)
          if !model.state.countries.isEmpty {
            Button(action: toggleCountries) {
              Image(systemName: model.showsCountries ? "chevron.up" : "chevron.down")
                .foregroundColor(accent)
                .frame(width: 37, height: 35)
                .background(surface)
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.showsCountries ? "Hide countries" : "Show countries")
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 14)

      if model.showsCountries {
        line.frame(height: 1)
        VStack(alignment: .leading, spacing: 9) {
          Text("Countries")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(secondary)
          ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 7) {
              ForEach(model.state.countries) { country in
                Button { countryAction(country.id) } label: {
                  VStack(spacing: 4) {
                    Text(country.flag).font(.system(size: 21))
                    Text(country.id).font(.system(size: 10, weight: .semibold))
                  }
                  .frame(maxWidth: .infinity, minHeight: 50)
                  .background(model.state.countryCode == country.id ? accent.opacity(0.21) : surface)
                  .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Connect to \(country.name)")
                .help(country.name)
                .disabled(!model.state.enabled)
              }
            }
          }
          .frame(height: 174)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
      }

      Spacer(minLength: 0)
      line.frame(height: 1)
      HStack {
        Button(action: quit) {
          Label("Quit", systemImage: "power")
            .foregroundColor(secondary)
        }
        Spacer()
        Button("Show Fortis VPN", action: showWindow)
          .foregroundColor(accent)
      }
      .buttonStyle(.plain)
      .font(.system(size: 12, weight: .semibold))
      .padding(.horizontal, 14)
      .frame(height: 44)
    }
    .foregroundColor(Color(red: 0.93, green: 0.96, blue: 0.97))
    .frame(width: 310)
    .frame(maxHeight: .infinity)
    .background(Color(red: 0.055, green: 0.085, blue: 0.12))
    .preferredColorScheme(.dark)
  }
}
