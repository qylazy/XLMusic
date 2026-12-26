import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var desktopControls: DesktopControls?
  private var updateInstaller: UpdateInstaller?
  private var titlebarLayoutObservation: NSKeyValueObservation?

  var titlebarInset: CGFloat {
    max(0, frame.height - contentLayoutRect.maxY)
  }

  func reveal() {
    if isMiniaturized { deminiaturize(nil) }
    makeKeyAndOrderFront(nil)
  }

  func integrateTitlebar() {
    styleMask.insert(.fullSizeContentView)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    titlebarSeparatorStyle = .none

    // Keep window drags in the space above Flutter's controls.
    guard let view = contentView, let layout = contentLayoutGuide as? NSLayoutGuide else {
      return
    }
    let dragArea = WindowDragArea()
    dragArea.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(dragArea)
    NSLayoutConstraint.activate([
      dragArea.topAnchor.constraint(equalTo: view.topAnchor),
      dragArea.bottomAnchor.constraint(equalTo: layout.topAnchor),
      dragArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      dragArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.isReleasedWhenClosed = false
    self.integrateTitlebar()
    self.minSize = NSSize(width: 640, height: 460)
    if let usable = (screen ?? NSScreen.main)?.visibleFrame {
      // Scale both axes equally so the window takes up 75% of the usable area.
      let scale = sqrt(0.75)
      let width = min(usable.width, max(minSize.width, usable.width * scale))
      let height = min(usable.height, max(minSize.height, usable.height * scale))
      setFrame(NSRect(x: usable.midX - width / 2, y: usable.midY - height / 2,
                      width: width, height: height).integral, display: false)
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    let messenger = flutterViewController.engine.binaryMessenger
    desktopControls = DesktopControls(window: self, messenger: messenger)
    PlaybackEvents.register(messenger)
    CoverReader.register(messenger)
    LocalAudioAnalysis.register(messenger)
    AccountBridge.register(messenger)
    QqConsent.register(messenger)
    registerUpdates(messenger)

    let window = FlutterMethodChannel(
      name: "com.xinglanzhenke.xlmusic/window",
      binaryMessenger: messenger)
    window.setMethodCallHandler { [weak self] call, reply in
      guard call.method == "appearance", let mode = call.arguments as? String else {
        reply(FlutterMethodNotImplemented)
        return
      }
      switch mode {
      case "light": self?.appearance = NSAppearance(named: .aqua)
      case "dark": self?.appearance = NSAppearance(named: .darkAqua)
      default: self?.appearance = nil
      }
      reply(self.map { Double($0.titlebarInset) })
    }
    titlebarLayoutObservation = observe(\.contentLayoutRect, options: [.new]) { [weak self] _, _ in
      guard let self else { return }
      window.invokeMethod("titlebarInset", arguments: Double(self.titlebarInset))
    }

    let access = LibraryAccess()
    let channel = FlutterMethodChannel(
      name: "com.xinglanzhenke.xlmusic/library",
      binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      guard call.method == "remember" else {
        reply(FlutterMethodNotImplemented)
        return
      }
      guard let paths = call.arguments as? [String] else {
        reply(FlutterError(code: "invalid_arguments", message: "音乐文件访问授权参数无效", details: nil))
        return
      }
      do {
        try access.remember(paths)
        reply(nil)
      } catch {
        reply(FlutterError(
          code: "bookmark_failed", message: "无法保存音乐文件的访问权限，请重新选择文件或文件夹", details: nil))
      }
    }
    super.awakeFromNib()
  }

  private func registerUpdates(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.xinglanzhenke.xlmusic/updates", binaryMessenger: messenger)
    let installer = UpdateInstaller(readCredential: AccountKeychain.readUpdateCredential) { failed in
      if failed { channel.invokeMethod("failed", arguments: ["code": "update"]) }
      channel.invokeMethod("finished", arguments: ["failed": failed])
    }
    updateInstaller = installer
    channel.setMethodCallHandler { [weak installer] call, reply in
      guard let installer else {
        return reply(FlutterError(code: "unavailable", message: nil, details: nil))
      }
      switch call.method {
      case "available":
        reply(installer.available)
      case "openCredentialPage":
        guard call.arguments == nil,
              let url = URL(string: "https://github.com/settings/personal-access-tokens/new?name=XLMusic+Updates&target_name=qylazy&contents=read"),
              NSWorkspace.shared.open(url)
        else { return reply(FlutterError(code: "open", message: nil, details: nil)) }
        reply(nil)
      case "readCredential", "writeCredential", "deleteCredential":
        Task { @MainActor in
          do {
            if call.method == "writeCredential" {
              guard let fields = call.arguments as? [String: Any], fields.count == 1,
                    let token = fields["token"] as? String, AccountKeychain.validUpdateCredential(token)
              else { return reply(FlutterError(code: "invalid", message: nil, details: nil)) }
              try await AccountKeychain.writeUpdateCredential(token)
            } else {
              guard call.arguments == nil else { return reply(FlutterError(code: "invalid", message: nil, details: nil)) }
              if call.method == "readCredential" { return reply(try await AccountKeychain.readUpdateCredential()) }
              try await AccountKeychain.deleteUpdateCredential()
            }
            reply(nil)
          } catch {
            reply(FlutterError(code: "credential", message: nil, details: nil))
          }
        }
      case "install":
        installer.install(call.arguments) { failure in
          if let failure {
            reply(FlutterError(code: failure.rawValue, message: nil, details: nil))
          } else {
            reply(nil)
          }
        }
      default:
        reply(FlutterMethodNotImplemented)
      }
    }
  }
}

private final class WindowDragArea: NSView {
  override func mouseDown(with event: NSEvent) {
    window?.performDrag(with: event)
  }
}

// The sandbox loses transient file-picker grants when the process exits.
// Keep read-only, app-scoped bookmarks for explicitly selected roots only.
final class LibraryAccess {
  struct Grant {
    let url: URL
    let stale: Bool
    let stop: () -> Void
  }

  private enum Failure: Error { case invalidPath }

  private static let key = "music-library.scopes.v1"
  private let defaults: UserDefaults
  private let makeBookmark: (URL) throws -> Data
  private var grants = [Grant]()
  private var bookmarks: [String: Data]

  init(
    defaults: UserDefaults = .standard,
    makeBookmark: @escaping (URL) throws -> Data = LibraryAccess.readOnlyBookmark,
    restore: (Data) throws -> Grant? = LibraryAccess.restoreBookmark
  ) {
    self.defaults = defaults
    self.makeBookmark = makeBookmark
    bookmarks = defaults.dictionary(forKey: Self.key) as? [String: Data] ?? [:]
    var refreshed = bookmarks
    for (path, data) in bookmarks {
      guard let grant = try? restore(data) else { continue }
      grants.append(grant)
      // Keep the old bookmark and the current grant if renewal fails during launch.
      if grant.stale, let updated = try? makeBookmark(grant.url) {
        refreshed[path] = updated
      }
    }
    save(refreshed)
  }

  func remember(_ paths: [String]) throws {
    var updated = bookmarks
    for path in paths {
      guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw Failure.invalidPath }
      updated[path] = try makeBookmark(URL(fileURLWithPath: path))
    }
    save(updated)
  }

  private func save(_ updated: [String: Data]) {
    guard updated != bookmarks else { return }
    defaults.set(updated, forKey: Self.key)
    bookmarks = updated
  }

  private static func readOnlyBookmark(_ url: URL) throws -> Data {
    try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                         includingResourceValuesForKeys: nil, relativeTo: nil)
  }

  private static func restoreBookmark(_ data: Data) throws -> Grant? {
    var stale = false
    let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                      relativeTo: nil, bookmarkDataIsStale: &stale)
    guard url.startAccessingSecurityScopedResource() else { return nil }
    return Grant(url: url, stale: stale, stop: { url.stopAccessingSecurityScopedResource() })
  }

  deinit {
    grants.forEach { $0.stop() }
  }
}
