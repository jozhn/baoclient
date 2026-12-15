import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var tray: NSStatusItem?

  override func performClose(_ sender: Any?) {
    orderOut(sender)
  }

  @objc private func showClient() {
    NSApp.activate(ignoringOtherApps: true)
    if isMiniaturized { deminiaturize(nil) }
    makeKeyAndOrderFront(nil)
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()

    isReleasedWhenClosed = false
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let image = NSApp.applicationIconImage.copy() as? NSImage
    image?.size = NSSize(width: 18, height: 18)
    item.button?.image = image
    item.button?.toolTip = "BaoClient"
    let menu = NSMenu()
    menu.addItem(withTitle: "显示", action: #selector(showClient), keyEquivalent: "").target = self
    menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    item.menu = menu
    tray = item
  }
}
