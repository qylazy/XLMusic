import Cocoa
import CoreAudio
import FlutterMacOS

/// Publishes events that require an explicit resume from the transport.
final class PlaybackEvents: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private var observers: [NSObjectProtocol] = []
  private var outputListener: AudioObjectPropertyListenerBlock?

  static func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterEventChannel(
      name: "com.xinglanzhenke.xlmusic/playback-events",
      binaryMessenger: messenger)
    channel.setStreamHandler(PlaybackEvents())
  }

  private static var outputProperty: AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    unsubscribe()
    sink = events
    let center = NSWorkspace.shared.notificationCenter
    observers = [
      center.addObserver(
        forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.sink?("sleep") },
      center.addObserver(
        forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.sink?("wake") },
    ]

    let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      self?.sink?("outputChanged")
    }
    var property = Self.outputProperty
    let status = AudioObjectAddPropertyListenerBlock(
      AudioObjectID(kAudioObjectSystemObject), &property, .main, listener)
    if status == noErr {
      outputListener = listener
    } else {
      NSLog("XLMusic: unable to observe the default output device (%d)", status)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    unsubscribe()
    return nil
  }

  private func unsubscribe() {
    sink = nil
    let center = NSWorkspace.shared.notificationCenter
    observers.forEach(center.removeObserver)
    observers.removeAll()
    if let listener = outputListener {
      var property = Self.outputProperty
      AudioObjectRemovePropertyListenerBlock(
        AudioObjectID(kAudioObjectSystemObject), &property, .main, listener)
      outputListener = nil
    }
  }

  deinit {
    unsubscribe()
  }
}
