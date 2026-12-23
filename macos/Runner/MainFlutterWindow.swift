import Cocoa
import FlutterMacOS
import ImageIO

private enum ClipboardImages {
  static let formats: [NSPasteboard.PasteboardType] = [
    .init("com.compuserve.gif"), .init("org.webmproject.webp"), .png, .init("public.jpeg"), .tiff,
  ]
  static let limit = 8 * 1024 * 1024
  enum Failure: Error { case tooLarge }

  static func mime(_ data: Data) -> String? {
    if data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { return "image/png" }
    if data.starts(with: [255, 216, 255]) { return "image/jpeg" }
    if data.starts(with: "GIF87a".utf8) || data.starts(with: "GIF89a".utf8) { return "image/gif" }
    if data.starts(with: "RIFF".utf8) && data.dropFirst(8).starts(with: "WEBP".utf8) {
      return "image/webp"
    }
    return nil
  }

  static func read(_ board: NSPasteboard) throws -> [[String: Any]] {
    var images: [[String: Any]] = []
    var remaining = 32 * 1024 * 1024
    func append(_ data: Data, type: String, name: String? = nil) throws {
      guard data.count <= min(limit, remaining) else { throw Failure.tooLarge }
      var image: [String: Any] = ["bytes": FlutterStandardTypedData(bytes: data), "type": type]
      image["name"] = name
      images.append(image)
      remaining -= data.count
    }

    // Finder also publishes filenames as text and may include preview images.
    if board.availableType(from: [.fileURL]) != nil {
      for item in board.pasteboardItems ?? [] {
        guard let value = item.string(forType: .fileURL), let url = URL(string: value),
              url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size >= 12,
              let file = try? FileHandle(forReadingFrom: url) else { continue }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 12), let type = mime(header) else { continue }
        guard size <= min(limit, remaining) else { throw Failure.tooLarge }
        try? file.seek(toOffset: 0)
        guard let data = try? file.read(upToCount: size + 1), data.count == size else { continue }
        try append(data, type: type, name: url.lastPathComponent)
      }
      return images
    }

    // Spreadsheet selections can include a bitmap alongside the text.
    guard board.availableType(from: [.string]) == nil,
          let format = board.availableType(from: formats),
          let data = board.data(forType: format) else { return [] }
    if format == .tiff {
      // A screenshot's uncompressed TIFF can be much larger than its PNG.
      guard data.count <= 64 * 1024 * 1024 else { throw Failure.tooLarge }
      guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0 else { return [] }
      guard width <= 16_777_216 / height else { throw Failure.tooLarge }
      guard let bitmap = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let png = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])
      else { return [] }
      try append(png, type: "image/png")
    } else if let type = mime(data) {
      try append(data, type: type)
    }
    return images
  }
}

private final class FileDropView: NSView {
  private let channel: FlutterMethodChannel
  private var dragID = 0
  private var accepting = false

  init(frame: NSRect, messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "baocode/drop", binaryMessenger: messenger)
    super.init(frame: frame)
    autoresizingMask = [.width, .height]
    registerForDraggedTypes([.fileURL])
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  // Leave ordinary clicks and scrolling to Flutter underneath.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  static func files(on board: NSPasteboard) -> [[String: Any]] {
    guard board.availableType(from: [.fileURL]) != nil,
          let urls = board.readObjects(forClasses: [NSURL.self],
                                       options: [.urlReadingFileURLsOnly: true]) as? [URL]
    else { return [] }
    return urls.compactMap { url in
      guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
            url.path.hasPrefix("/") else { return nil }
      let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
      let directory = info?.isDirectory == true && info?.isPackage != true
      return ["path": url.path, "directory": directory]
    }
  }

  private func position(_ sender: NSDraggingInfo) -> [String: Any] {
    let point = convert(sender.draggingLocation, from: nil)
    return ["x": Double(point.x), "y": Double(isFlipped ? point.y : bounds.height - point.y)]
  }

  private func update(_ arguments: [String: Any]) -> NSDragOperation {
    // AppKit needs an immediate answer. Use Flutter's last one for this drag.
    channel.invokeMethod("dragUpdate", arguments: arguments) { [weak self, dragID] answer in
      guard let self, self.dragID == dragID else { return }
      self.accepting = answer as? Bool ?? false
    }
    return accepting ? .copy : []
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    dragID += 1
    accepting = false
    var arguments = position(sender)
    arguments["files"] = Self.files(on: sender.draggingPasteboard)
    return update(arguments)
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    update(position(sender))
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    dragID += 1
    accepting = false
    channel.invokeMethod("dragExit", arguments: nil)
  }

  override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    accepting
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    dragID += 1
    accepting = false
    var arguments = position(sender)
    let files = Self.files(on: sender.draggingPasteboard)
    arguments["files"] = files
    channel.invokeMethod("drop", arguments: arguments)
    return !files.isEmpty
  }
}

private final class ContextMenu: NSMenu {
  private var answer: FlutterResult?
  // AppKit may send the action after tracking ends. Item targets are weak.
  private var keepAlive: ContextMenu?

  init(items: [[String: Any]], answer: @escaping FlutterResult) {
    self.answer = answer
    super.init(title: "")
    autoenablesItems = false
    for item in items {
      if item["separator"] as? Bool == true {
        addItem(.separator())
        continue
      }
      guard let id = item["id"] as? String, let label = item["label"] as? String else { continue }
      let row = NSMenuItem(title: label, action: #selector(choose(_:)),
                           keyEquivalent: item["key"] as? String ?? "")
      row.keyEquivalentModifierMask = .command
      row.target = self
      row.representedObject = id
      row.isEnabled = item["enabled"] as? Bool ?? true
      addItem(row)
    }
  }

  required init(coder: NSCoder) {
    super.init(coder: coder)
  }

  func show(at point: NSPoint, in view: NSView) {
    keepAlive = self
    if numberOfItems > 0 && popUp(positioning: nil, at: point, in: view) {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
        self?.finish(nil)
      }
    } else {
      finish(nil)
    }
  }

  @objc private func choose(_ sender: NSMenuItem) {
    finish(sender.representedObject as? String)
  }

  private func finish(_ id: String?) {
    let result = answer
    answer = nil
    keepAlive = nil
    result?(id)
  }
}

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

    let drops = FileDropView(frame: flutterViewController.view.frame,
                             messenger: flutterViewController.engine.binaryMessenger)
    content.view.addSubview(drops, positioned: .above, relativeTo: flutterViewController.view)

    attention = Attention(messenger: flutterViewController.engine.binaryMessenger) { [weak self] in
      self?.showClient()
    }
    appearanceChannel = FlutterMethodChannel(
      name: "baocode/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    appearanceChannel?.setMethodCallHandler { [weak self, weak content, weak flutterViewController] call, result in
      if call.method == "showContextMenu" {
        guard let args = call.arguments as? [String: Any],
              let items = args["items"] as? [[String: Any]],
              let x = args["x"] as? Double, let y = args["y"] as? Double,
              x.isFinite, y.isFinite, let view = flutterViewController?.view,
              view.window?.isVisible == true else {
          result(nil)
          return
        }
        let point = NSPoint(x: view.bounds.minX + x,
                            y: view.isFlipped ? view.bounds.minY + y : view.bounds.maxY - y)
        ContextMenu(items: items, answer: result).show(at: point, in: view)
        return
      }
      if call.method == "installUpdate", let path = call.arguments as? String {
        AppUpdate.install(archive: URL(fileURLWithPath: path), result: result)
        return
      }
      if call.method == "waitForPreviousInstance" {
        AppUpdate.waitForPreviousInstance(result)
        return
      }
      if call.method == "canPaste" {
        let types: [NSPasteboard.PasteboardType] = [.string, .fileURL] + ClipboardImages.formats
        result(NSPasteboard.general.availableType(from: types) != nil)
        return
      }
      if call.method == "readPasteboardFiles" {
        result(FileDropView.files(on: .general))
        return
      }
      if call.method == "readPasteboardImages" {
        do {
          result(try ClipboardImages.read(.general))
        } catch {
          result(FlutterError(code: "image_too_large", message: "Clipboard image limit exceeded", details: nil))
        }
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
