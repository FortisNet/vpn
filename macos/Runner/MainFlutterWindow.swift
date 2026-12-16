import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var menuBar: FortisMenuBar?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentMinSize = NSSize(width: 850, height: 585)
    let contentSize = NSSize(width: 1120, height: 730)
    self.appearance = NSAppearance(named: .darkAqua)
    self.contentViewController = flutterViewController
    self.setContentSize(contentSize)
    self.center()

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
