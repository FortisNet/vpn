import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var menuBar: FortisMenuBar?

  private var expandedWidth: CGFloat = 1000
  private var globeVisible = true

  private func showGlobe(_ visible: Bool) {
    guard visible != globeVisible else { return }
    globeVisible = visible
    let visibleFrame = screen?.visibleFrame ?? frame
    let current = contentRect(forFrameRect: frame)
    if !visible { expandedWidth = max(850, current.width) }
    let width = visible ? min(expandedWidth, visibleFrame.width) : 408
    contentMinSize = NSSize(width: visible ? min(850, width) : 390, height: 585)
    guard !styleMask.contains(.fullScreen) else { return }
    var target = frame
    target.size.width = width
    target.origin.x = max(visibleFrame.minX, min(frame.minX, visibleFrame.maxX - width))
    setFrame(target, display: true)
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentMinSize = NSSize(width: 850, height: 585)
    let contentSize = NSSize(width: 1120, height: 730)
    self.appearance = NSAppearance(named: .darkAqua)
    self.contentViewController = flutterViewController
    self.setContentSize(contentSize)
    self.center()

    let windowChannel = FlutterMethodChannel(
      name: "io.fortisnet.vpn/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "globe", let visible = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.showGlobe(visible)
      result(nil)
    }
    TunnelManager.register(on: flutterViewController.engine.binaryMessenger)
    RegisterGeneratedPlugins(registry: flutterViewController)
    menuBar = FortisMenuBar(window: self, messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()

    #if DEBUG
    // Launch Services can cache an older icon when Flutter rebuilds in place.
    if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
       let shield = NSImage(contentsOf: url) {
      NSApp.applicationIconImage = shield
    }
    #endif
  }

  override func close() {
    orderOut(nil)
  }

  @IBAction func showMenuBarControls(_ sender: Any?) {
    DispatchQueue.main.async { [weak self] in self?.menuBar?.show() }
  }
}
