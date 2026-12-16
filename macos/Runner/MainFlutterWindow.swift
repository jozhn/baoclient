import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var appearanceChannel: FlutterMethodChannel?
  private var attention: Attention?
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
    flutterViewController.backgroundColor = .clear
    let content = VibrantContent(flutter: flutterViewController, size: contentView?.bounds.size ?? windowFrame.size)
    content.blurred = false
    self.contentViewController = content
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()

    attention = Attention(messenger: flutterViewController.engine.binaryMessenger) { [weak self] in
      self?.showClient()
    }
    appearanceChannel = FlutterMethodChannel(
      name: "baocode/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    appearanceChannel?.setMethodCallHandler { [weak self, weak content] call, result in
      if call.method == "installUpdate", let path = call.arguments as? String {
        AppUpdate.install(archive: URL(fileURLWithPath: path), result: result)
        return
      }
      if call.method == "waitForPreviousInstance" {
        AppUpdate.waitForPreviousInstance(result)
        return
      }
      if call.method == "writePasteboardImage",
         let args = call.arguments as? [String: Any],
         let data = (args["bytes"] as? FlutterStandardTypedData)?.data,
         let image = NSImage(data: data) {
        let board = NSPasteboard.general
        board.clearContents()
        result(board.writeObjects([image]))
        return
      }
      guard call.method == "setWindowBlur", let enabled = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      content?.blurred = enabled
      self?.isOpaque = !enabled
      self?.backgroundColor = enabled ? .clear : .windowBackgroundColor
      result(nil)
    }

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

private class VibrantContent: NSViewController {
  private let flutter: FlutterViewController
  private let size: NSSize
  private var material: NSVisualEffectView?

  var blurred = true {
    didSet { apply() }
  }

  private func apply() {
    guard let material else { return }
    material.blendingMode = blurred ? .behindWindow : .withinWindow
    // Dimmed while another window is in front, as the system's sidebars.
    material.state = blurred ? .followsWindowActiveState : .inactive
  }

  init(flutter: FlutterViewController, size: NSSize) {
    self.flutter = flutter
    self.size = size
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func loadView() {
    let material = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    material.material = .sidebar
    self.material = material
    apply()
    addChild(flutter)
    flutter.view.frame = material.bounds
    flutter.view.autoresizingMask = [.width, .height]
    material.addSubview(flutter.view)
    view = material
  }
}
