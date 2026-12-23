import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var menuBar: FortisMenuBar?

  private let compactWidth: CGFloat = 408
  private var expandedWidth: CGFloat = 906

  private func showGlobe(_ visible: Bool) {
    let visibleFrame = screen?.visibleFrame ?? frame
    let current = contentRect(forFrameRect: frame)
    if !visible && current.width > compactWidth { expandedWidth = max(850, current.width) }
    let width = visible ? min(expandedWidth, visibleFrame.width) : compactWidth
    contentMinSize = NSSize(width: 390, height: 585)
    guard !styleMask.contains(.fullScreen) else { return }
    var target = frame
    target.size.width = width
    target.origin.x = max(visibleFrame.minX, min(frame.minX, visibleFrame.maxX - width))
    setFrame(target, display: true)
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentMinSize = NSSize(width: 850, height: 585)
    // The first collapse remembers this width for the globe button.
    let contentSize = NSSize(width: expandedWidth, height: 730)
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
