import Carbon.HIToolbox
import Cocoa
import FlutterMacOS
import UserNotifications

final class DesktopControls: NSObject, UNUserNotificationCenterDelegate {
  static let backgroundKey = "music.background-playback"
  private static let signature: OSType = 0x584C4D55 // XLMU

  private struct Shortcut {
    let name: String
    let code: UInt32
    let modifiers: UInt32
  }

  private weak var window: MainFlutterWindow?
  private let channel: FlutterMethodChannel
  private var listener: EventHandlerRef?
  private var shortcuts: [UInt32: Shortcut] = [:]
  private var active: [UInt32: EventHotKeyRef] = [:]
  private var paused = false

  init(window: MainFlutterWindow, messenger: FlutterBinaryMessenger) {
    self.window = window
    channel = FlutterMethodChannel(
      name: "com.xinglanzhenke.xlmusic/controls", binaryMessenger: messenger)
    super.init()
    UNUserNotificationCenter.current().delegate = self
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self else { reply(FlutterMethodNotImplemented); return }
      self.handle(call, reply)
    }
  }

  deinit {
    for ref in active.values { UnregisterEventHotKey(ref) }
    if let listener { RemoveEventHandler(listener) }
  }

  private func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    switch call.method {
    case "background":
      guard let value = call.arguments as? Bool else { reply(FlutterMethodNotImplemented); return }
      UserDefaults.standard.set(value, forKey: Self.backgroundKey)
      reply(nil)
    case "openLyricsWebsite":
      guard let address = call.arguments as? String, address == "https://gc.xinglanzhenke.com/",
            let url = URL(string: address), NSWorkspace.shared.open(url) else {
        return reply(FlutterError(code: "open", message: "无法打开歌词桌面官网", details: nil))
      }
      reply(nil)
    case "reveal":
      NSApp.activate(ignoringOtherApps: true)
      window?.reveal()
      reply(nil)
    case "authorizeNotifications":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
        DispatchQueue.main.async { reply(granted) }
      }
    case "nowPlaying":
      guard let values = call.arguments as? [String: Any], let title = values["title"] as? String else {
        reply(FlutterMethodNotImplemented)
        return
      }
      postTrack(title: title, artist: values["artist"] as? String ?? "")
      reply(nil)
    case "pauseShortcuts":
      guard let value = call.arguments as? Bool else { reply(FlutterMethodNotImplemented); return }
      paused = value
      if paused {
        for ref in active.values { UnregisterEventHotKey(ref) }
        active.removeAll()
      } else {
        for (id, shortcut) in shortcuts where active[id] == nil {
          _ = register(id, shortcut)
        }
      }
      reply(nil)
    case "setShortcut":
      setShortcut(call.arguments, reply)
    default:
      reply(FlutterMethodNotImplemented)
    }
  }

  private func postTrack(title: String, artist: String) {
    let content = UNMutableNotificationContent()
    content.title = String(title.prefix(160))
    content.body = String(artist.prefix(160))
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: "xl-now-playing", content: content, trigger: nil)
    )
  }

  private func setShortcut(_ arguments: Any?, _ reply: FlutterResult) {
    guard let values = arguments as? [String: Any], let raw = values["command"] as? Int,
          (0..<7).contains(raw), let name = values["name"] as? String else {
      reply(FlutterMethodNotImplemented)
      return
    }
    let id = UInt32(raw)
    let previous = shortcuts[id]
    guard let binding = values["binding"] as? [String: Any] else {
      unregister(id)
      shortcuts.removeValue(forKey: id)
      reply(nil)
      return
    }
    guard let physical = binding["physical"] as? Int, (0x70000...0x700ff).contains(physical),
          let code = Self.keyCodes[physical - 0x70000],
          let flags = binding["modifiers"] as? Int, (0...15).contains(flags), flags & 14 != 0 else {
      reply(FlutterError(code: "unsupported", message: nil, details: nil))
      return
    }
    let modifiers = (flags & 1 == 0 ? 0 : shiftKey) | (flags & 2 == 0 ? 0 : controlKey)
      | (flags & 4 == 0 ? 0 : optionKey) | (flags & 8 == 0 ? 0 : cmdKey)
    let next = Shortcut(name: name, code: code, modifiers: UInt32(modifiers))
    unregister(id)
    guard register(id, next) else {
      if let previous, !paused { _ = register(id, previous) }
      reply(FlutterError(code: "occupied", message: nil, details: nil))
      return
    }
    if paused { unregister(id) }
    shortcuts[id] = next
    reply(nil)
  }

  private func unregister(_ id: UInt32) {
    if let ref = active.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
  }

  private func register(_ id: UInt32, _ shortcut: Shortcut) -> Bool {
    let target = GetApplicationEventTarget()
    if listener == nil {
      var kind = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      let status = InstallEventHandler(target, { _, event, data in
        guard let event, let data else { return OSStatus(eventNotHandledErr) }
        return Unmanaged<DesktopControls>.fromOpaque(data).takeUnretainedValue().receive(event)
      }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &listener)
      if status != noErr { return false }
    }

    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      shortcut.code, shortcut.modifiers, EventHotKeyID(signature: Self.signature, id: id),
      target, 0, &ref)
    guard status == noErr, let ref else { return false }
    active[id] = ref
    return true
  }

  private func receive(_ event: EventRef) -> OSStatus {
    var key = EventHotKeyID()
    let result = GetEventParameter(
      event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
      nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
    guard result == noErr, key.signature == Self.signature,
          !paused, let shortcut = shortcuts[key.id] else { return OSStatus(eventNotHandledErr) }
    channel.invokeMethod("shortcut", arguments: shortcut.name)
    return noErr
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }

  // USB HID keyboard usage to macOS virtual key code. The physical chord stays
  // consistent when the keyboard's input language changes.
  private static let keyCodes: [Int: UInt32] = {
    let letters: [UInt32] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31,
                              35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
    let digits: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]
    let functions: [UInt32] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
    var map: [Int: UInt32] = [
      0x28: 36, 0x2a: 51, 0x2b: 48, 0x2c: 49, 0x2d: 27, 0x2e: 24, 0x2f: 33, 0x30: 30,
      0x31: 42, 0x33: 41, 0x34: 39, 0x35: 50, 0x36: 43, 0x37: 47, 0x38: 44,
      0x4a: 115, 0x4b: 116, 0x4c: 117, 0x4d: 119, 0x4e: 121,
      0x4f: 124, 0x50: 123, 0x51: 125, 0x52: 126,
    ]
    for (start, codes) in [(4, letters), (0x1e, digits), (0x3a, functions)] {
      for (index, code) in codes.enumerated() { map[start + index] = code }
    }
    return map
  }()
}
