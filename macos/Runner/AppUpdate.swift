import Cocoa
import FlutterMacOS
import Security

/// The download service verifies the archive. Only the running app's own
/// bundle can be replaced, and only in a directory the sandbox lets us write.
enum AppUpdate {
  private static let files = FileManager.default
  // Launch Services ignores arguments from sandboxed callers. Both versions
  // share this container, even while their app bundles are being exchanged.
  private static let handoff = files.temporaryDirectory.appendingPathComponent("baoclient-update.pid")
  private enum Failure: Error { case invalidBundle, swapFailed }

  // Launch Services starts the new instance before confirming success to the
  // old one. Wait for it to release the pairing identity before connecting.
  static func waitForPreviousInstance(_ result: @escaping FlutterResult) {
    guard let value = try? String(contentsOf: handoff, encoding: .utf8),
          let pid = Int32(value), pid != ProcessInfo.processInfo.processIdentifier,
          let previous = NSRunningApplication(processIdentifier: pid),
          previous.bundleIdentifier == Bundle.main.bundleIdentifier else {
      try? files.removeItem(at: handoff)
      result(nil)
      return
    }
    func check(_ remaining: Int) {
      if previous.isTerminated {
        try? files.removeItem(at: handoff)
        result(nil)
      } else if remaining == 0 {
        result(FlutterError(code: "previous_instance", message: "BaoClient is still running", details: nil))
      } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { check(remaining - 1) }
      }
    }
    check(300)
  }

  static func install(archive: URL, result: @escaping FlutterResult) {
    let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
    let directory = app.deletingLastPathComponent()
    guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
          (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly != true else {
      result(FlutterError(code: "read_only", message: "Move BaoClient to Applications first", details: nil))
      return
    }
    let staging = directory.appendingPathComponent(".baoclient-update-" + UUID().uuidString)
    func reserveStaging() throws {
      try files.createDirectory(at: staging, withIntermediateDirectories: false,
                                attributes: [.posixPermissions: 0o700])
    }
    do {
      try reserveStaging()
    } catch {
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      panel.canCreateDirectories = false
      panel.directoryURL = directory
      let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
      panel.message = chinese ? "请选择 BaoClient 所在的文件夹，以允许更新应用。" :
        "Select the folder containing BaoClient to allow this update."
      panel.prompt = chinese ? "允许更新" : "Allow update"
      guard panel.runModal() == .OK,
            panel.url?.resolvingSymlinksInPath().path == directory.path else {
        result(FlutterError(code: "cancelled", message: nil, details: nil))
        return
      }
      do {
        try reserveStaging()
      } catch {
        result(FlutterError(code: "read_only", message: error.localizedDescription, details: nil))
        return
      }
    }
    let replacement = staging.appendingPathComponent("BaoClient.app")
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        // A subprocess need not inherit access granted through NSOpenPanel.
        let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: temp) }
        let unpack = Process()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unpack.arguments = ["-x", "-k", archive.path, temp.path]
        try unpack.run()
        unpack.waitUntilExit()
        guard unpack.terminationStatus == 0 else { throw Failure.invalidBundle }
        try files.copyItem(at: temp.appendingPathComponent("BaoClient.app"), to: replacement)
        try validate(replacement, archive: archive, current: app)
        try String(ProcessInfo.processInfo.processIdentifier).write(
          to: handoff, atomically: true, encoding: .utf8)
        try swap(app, replacement)
      } catch {
        try? files.removeItem(at: handoff)
        try? files.removeItem(at: staging)
        DispatchQueue.main.async {
          result(FlutterError(code: "install_failed", message: error.localizedDescription, details: nil))
        }
        return
      }
      DispatchQueue.main.async {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: config) { launched, error in
          DispatchQueue.main.async {
            guard let launched, launched.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  error == nil else {
              try? files.removeItem(at: handoff)
              // Keep the backup if the system cannot put it back.
              if (try? swap(app, replacement)) != nil { try? files.removeItem(at: staging) }
              result(FlutterError(code: "relaunch_failed", message: error?.localizedDescription, details: nil))
              return
            }
            try? files.removeItem(at: staging)
            result(nil)
            NSApp.terminate(nil)
          }
        }
      }
    }
  }

  // Both bundles are on the same volume. A failed exchange leaves both intact.
  static func swap(_ app: URL, _ replacement: URL) throws {
    guard renamex_np(app.path, replacement.path, UInt32(RENAME_SWAP)) == 0 else {
      throw Failure.swapFailed
    }
  }

  private static func validate(_ replacement: URL, archive: URL, current: URL) throws {
    guard replacement.resolvingSymlinksInPath().path == replacement.path,
          let bundle = Bundle(url: replacement),
          bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
          let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
          let old = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
          version.compare(old, options: .numeric) == .orderedDescending,
          archive.lastPathComponent.hasPrefix("BaoClient-\(version)-macos-"),
          archive.pathExtension == "zip",
          let binary = bundle.executableURL,
          binary.resolvingSymlinksInPath().path == replacement.appendingPathComponent("Contents/MacOS/BaoClient").path,
          files.isExecutableFile(atPath: binary.path) else { throw Failure.invalidBundle }
    let team = try signingTeam(current)
    guard try signingTeam(replacement) == team else { throw Failure.invalidBundle }
  }

  private static func signingTeam(_ url: URL) throws -> String? {
    var code: SecStaticCode?
    var info: CFDictionary?
    let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
          SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
          SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let signing = info as? [String: Any] else { throw Failure.invalidBundle }
    // Ad hoc releases have no team. A Developer ID build must keep its team.
    return signing[kSecCodeInfoTeamIdentifier as String] as? String
  }
}
