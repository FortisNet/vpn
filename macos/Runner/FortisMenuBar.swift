import Cocoa
import FlutterMacOS
import SwiftUI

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
    popover.contentSize = NSSize(width: 310, height: 140 + countriesHeight + errorHeight)
  }

  private func updateIcon(connected: Bool) {
    let symbol = connected ? "shield.lefthalf.filled" : "shield"
    statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Fortis VPN")
    statusItem.button?.toolTip = connected ? "Fortis VPN · \(model.state.status)" : "Fortis VPN · Disconnected"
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

private struct TrayState {
  let mode: String
  let status: String
  let action: String
  let enabled: Bool
  let connected: Bool
  let countryCode: String?
  let error: String?
  let countries: [TrayCountry]

  init(payload: [String: Any] = [:]) {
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
          Image(systemName: model.state.connected ? "checkmark.shield" : "shield")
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
