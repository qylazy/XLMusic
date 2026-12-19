import AppKit
import Foundation
import WebKit

/// Native macOS AppKit presentation window for isolated official music-platform
/// web pages.
///
/// Responsibility boundary:
/// - Owns only the native window chrome, appearance synchronization, read-only
///   origin/HTTPS indicators, and idempotent close lifecycle.
/// - Never replaces `WKWebView` delegates, never reads/writes cookies or website
///   data stores, and never injects scripts.
@MainActor
final class AccountPanel {
  private let sourceTitle: String
  private let webView: WKWebView
  private let onClose: () -> Void

  private var window: NSWindow?
  private var headerView: AccountPanelHeaderView?
  private var webContainer: NSView?
  private var delegateProxy: AccountPanelWindowDelegate?
  private var webObservations: [NSKeyValueObservation] = []
  private var appearanceObservation: NSKeyValueObservation?

  private var isShown = false
  private var isClosed = false
  private var didNotifyClose = false

  init(title: String, webView: WKWebView, onClose: @escaping () -> Void) {
    self.sourceTitle = title
    self.webView = webView
    self.onClose = onClose
  }

  deinit {
    for observation in webObservations {
      observation.invalidate()
    }
    appearanceObservation?.invalidate()
  }

  /// Presents the isolated official web window, or brings it to front if
  /// already shown. Does nothing after `close()` has completed.
  func show() {
    guard !isClosed else { return }

    if let existingWindow = window, isShown {
      syncAppearanceFromHostWindow()
      existingWindow.makeKeyAndOrderFront(nil)
      return
    }

    let panelWindow = makeWindow()
    self.window = panelWindow
    self.isShown = true

    attachWebViewIfNeeded()
    bindWebObservations()
    bindHostAppearanceObservation()
    syncAppearanceFromHostWindow()
    syncChromeState()
    positionWindow(panelWindow)

    panelWindow.makeKeyAndOrderFront(nil)
  }

  /// Safely closes the window, detaches the hosted `WKWebView`, releases all
  /// read-only KVO observers, and notifies `onClose` at most once.
  func close() {
    guard !isClosed else { return }
    isClosed = true
    isShown = false

    invalidateObservations()

    if let activeWindow = window {
      activeWindow.delegate = nil
      window = nil
      if activeWindow.isVisible {
        activeWindow.orderOut(nil)
      }
      activeWindow.close()
    }
    delegateProxy = nil

    detachWebView()
    notifyCloseOnce()
  }

  // MARK: - Window Construction

  private func makeWindow() -> NSWindow {
    let defaultRect = NSRect(x: 0, y: 0, width: 980, height: 680)
    let style: NSWindow.StyleMask = [
      .titled,
      .closable,
      .miniaturizable,
      .resizable,
      .fullSizeContentView,
    ]

    let panelWindow = NSWindow(
      contentRect: defaultRect,
      styleMask: style,
      backing: .buffered,
      defer: false
    )
    panelWindow.isReleasedWhenClosed = false
    panelWindow.minSize = NSSize(width: 560, height: 420)
    panelWindow.title = "\(sourceTitle) · 官方网页"
    panelWindow.titleVisibility = .hidden
    panelWindow.titlebarAppearsTransparent = true
    panelWindow.isMovableByWindowBackground = false
    panelWindow.tabbingMode = .disallowed
    panelWindow.backgroundColor = AccountPanelPalette.canvas

    let proxy = AccountPanelWindowDelegate { [weak self] in
      self?.handleWindowWillClose()
    }
    self.delegateProxy = proxy
    panelWindow.delegate = proxy

    let rootView = AccountPanelRootView()
    rootView.translatesAutoresizingMaskIntoConstraints = true
    rootView.autoresizingMask = [.width, .height]
    rootView.frame = defaultRect

    let header = AccountPanelHeaderView(
      sourceTitle: sourceTitle,
      onBack: { [weak self] in
        guard let self, self.webView.canGoBack else { return }
        self.webView.goBack()
      },
      onForward: { [weak self] in
        guard let self, self.webView.canGoForward else { return }
        self.webView.goForward()
      },
      onReloadOrStop: { [weak self] in
        guard let self else { return }
        if self.webView.isLoading {
          self.webView.stopLoading()
        } else {
          self.webView.reload()
        }
      },
      onClose: { [weak self] in
        self?.close()
      }
    )
    header.translatesAutoresizingMaskIntoConstraints = false
    self.headerView = header

    let container = AccountPanelSurfaceView(color: AccountPanelPalette.panel)
    container.translatesAutoresizingMaskIntoConstraints = false
    self.webContainer = container

    rootView.addSubview(header)
    rootView.addSubview(container)

    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: rootView.topAnchor),
      header.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
      header.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
      header.heightAnchor.constraint(equalToConstant: 52),

      container.topAnchor.constraint(equalTo: header.bottomAnchor),
      container.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
      container.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
      container.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
    ])

    panelWindow.contentView = rootView
    return panelWindow
  }

  private func positionWindow(_ panelWindow: NSWindow) {
    if let hostWindow = findHostWindow(), hostWindow !== panelWindow {
      let hostFrame = hostWindow.frame
      let size = panelWindow.frame.size
      let origin = NSPoint(
        x: hostFrame.midX - size.width * 0.5,
        y: hostFrame.midY - size.height * 0.5
      )
      if let visible = (hostWindow.screen ?? NSScreen.main)?.visibleFrame {
        let clampedX = min(max(origin.x, visible.minX + 16), max(visible.minX + 16, visible.maxX - size.width - 16))
        let clampedY = min(max(origin.y, visible.minY + 16), max(visible.minY + 16, visible.maxY - size.height - 16))
        panelWindow.setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
        return
      }
    }
    panelWindow.center()
  }

  private func attachWebViewIfNeeded() {
    guard let container = webContainer else { return }
    if webView.superview !== container {
      webView.removeFromSuperview()
      webView.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(webView)
      NSLayoutConstraint.activate([
        webView.topAnchor.constraint(equalTo: container.topAnchor),
        webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      ])
    }
  }

  private func detachWebView() {
    if let container = webContainer, webView.superview === container {
      webView.removeFromSuperview()
    }
    webContainer = nil
    headerView = nil
  }

  // MARK: - Read-only WebView & Appearance Observation

  private func bindWebObservations() {
    invalidateWebObservations()

    let notify: @Sendable () -> Void = { [weak self] in
      Task { @MainActor [weak self] in
        self?.syncChromeState()
      }
    }

    webObservations = [
      webView.observe(\.url, options: [.initial, .new]) { _, _ in notify() },
      webView.observe(\.title, options: [.initial, .new]) { _, _ in notify() },
      webView.observe(\.hasOnlySecureContent, options: [.initial, .new]) { _, _ in notify() },
      webView.observe(\.isLoading, options: [.initial, .new]) { _, _ in notify() },
      webView.observe(\.estimatedProgress, options: [.initial, .new]) { _, _ in notify() },
      webView.observe(\.canGoBack, options: [.initial, .new]) { _, _ in notify() },
      webView.observe(\.canGoForward, options: [.initial, .new]) { _, _ in notify() },
    ]
  }

  private func bindHostAppearanceObservation() {
    appearanceObservation?.invalidate()
    appearanceObservation = nil

    guard let hostWindow = findHostWindow() else { return }
    appearanceObservation = hostWindow.observe(\.appearance, options: [.new]) { [weak self] _, _ in
      Task { @MainActor [weak self] in
        self?.syncAppearanceFromHostWindow()
      }
    }
  }

  private func findHostWindow() -> NSWindow? {
    guard let app = NSApp else { return nil }
    if let main = app.mainWindow, main !== window {
      return main
    }
    return app.windows.first { candidate in
      candidate !== window && candidate.isVisible && candidate.canBecomeMain
    }
  }

  private func syncAppearanceFromHostWindow() {
    guard let panelWindow = window else { return }
    if let hostWindow = findHostWindow() {
      panelWindow.appearance = hostWindow.appearance
    } else {
      panelWindow.appearance = nil
    }
    panelWindow.backgroundColor = AccountPanelPalette.canvas
    headerView?.needsDisplay = true
    webContainer?.needsDisplay = true
  }

  private func syncChromeState() {
    guard !isClosed else { return }

    let url = webView.url
    let host = url?.host?.trimmingCharacters(in: .whitespacesAndNewlines)
    let scheme = url?.scheme?.lowercased()
    let isLoading = webView.isLoading
    let isHttps = scheme == "https" && !(host ?? "").isEmpty

    let securityState: AccountPanelSecurityState
    if url == nil {
      securityState = .connecting
    } else if isHttps {
      if webView.hasOnlySecureContent {
        securityState = .verifiedHttps(host: host ?? "")
      } else if isLoading {
        securityState = .loadingHttps(host: host ?? "")
      } else {
        securityState = .mixedContentHttps(host: host ?? "")
      }
    } else {
      let label = (host?.isEmpty == false ? host : nil) ?? scheme ?? "未知地址"
      securityState = .nonHttps(label: label)
    }

    let pageTitle = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if let panelWindow = window {
      if pageTitle.isEmpty {
        panelWindow.title = "\(sourceTitle) · 官方网页"
      } else {
        panelWindow.title = "\(sourceTitle) · \(pageTitle)"
      }
    }

    headerView?.apply(
      security: securityState,
      fullOriginTooltip: makeOriginTooltip(url: url),
      canGoBack: webView.canGoBack,
      canGoForward: webView.canGoForward,
      isLoading: isLoading,
      progress: webView.estimatedProgress
    )
  }

  private func makeOriginTooltip(url: URL?) -> String {
    guard let url else {
      return "\(sourceTitle) 官方隔离窗口，正在等待页面加载"
    }
    let scheme = url.scheme?.lowercased() ?? "unknown"
    let host = url.host ?? "未知域名"
    return "官方隔离会话 · \(scheme)://\(host)"
  }

  // MARK: - Teardown Helpers

  private func handleWindowWillClose() {
    guard !isClosed else { return }
    isClosed = true
    isShown = false
    invalidateObservations()
    window?.delegate = nil
    window = nil
    delegateProxy = nil
    detachWebView()
    notifyCloseOnce()
  }

  private func invalidateWebObservations() {
    for observation in webObservations {
      observation.invalidate()
    }
    webObservations.removeAll()
  }

  private func invalidateObservations() {
    invalidateWebObservations()
    appearanceObservation?.invalidate()
    appearanceObservation = nil
  }

  private func notifyCloseOnce() {
    guard !didNotifyClose else { return }
    didNotifyClose = true
    onClose()
  }
}

// MARK: - Window Delegate Proxy

@MainActor
private final class AccountPanelWindowDelegate: NSObject, NSWindowDelegate {
  private let onWillClose: () -> Void

  init(onWillClose: @escaping () -> Void) {
    self.onWillClose = onWillClose
    super.init()
  }

  func windowWillClose(_ notification: Notification) {
    onWillClose()
  }
}

// MARK: - Adaptive XLMusic Palette (Day / Night)

private enum AccountPanelPalette {
  private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
    NSColor(name: nil) { appearance in
      let match = appearance.bestMatch(from: [.darkAqua, .aqua])
      return match == .darkAqua ? dark : light
    }
  }

  private static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    let r = CGFloat((value >> 16) & 0xff) / 255.0
    let g = CGFloat((value >> 8) & 0xff) / 255.0
    let b = CGFloat(value & 0xff) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
  }

  static let canvas = adaptive(light: hex(0xf7f9fc), dark: hex(0x121720))
  static let rail = adaptive(light: hex(0xeff4f9), dark: hex(0x0e131b))
  static let panel = adaptive(light: hex(0xffffff), dark: hex(0x19202c))
  static let panelMuted = adaptive(light: hex(0xf1f5fa), dark: hex(0x202938))
  static let panelHover = adaptive(light: hex(0xe8f0f8), dark: hex(0x253143))
  static let line = adaptive(light: hex(0xe3ecf4), dark: hex(0x253042))
  static let lineStrong = adaptive(light: hex(0xcfdceb), dark: hex(0x344359))
  static let ink = adaptive(light: hex(0x182230), dark: hex(0xedf3f9))
  static let muted = adaptive(light: hex(0x5d6c82), dark: hex(0x97a7bc))
  static let subtle = adaptive(light: hex(0x8998ad), dark: hex(0x68778e))
  static let accent = adaptive(light: hex(0x0b8173), dark: hex(0x4cd4be))
  static let accentInk = adaptive(light: hex(0x0a7467), dark: hex(0x5ee0cb))
  static let accentSoft = adaptive(light: hex(0xe2f5f2), dark: hex(0x1a3539))
  static let accentWarm = adaptive(light: hex(0xc9782d), dark: hex(0xf2b46e))
  static let accentWarmSoft = adaptive(
    light: hex(0xc9782d, alpha: 0.12),
    dark: hex(0xf2b46e, alpha: 0.16)
  )
}

// MARK: - Security Indicator Model

private enum AccountPanelSecurityState {
  case connecting
  case verifiedHttps(host: String)
  case loadingHttps(host: String)
  case mixedContentHttps(host: String)
  case nonHttps(label: String)
}

// MARK: - Root & Surface Views

private final class AccountPanelRootView: NSView {
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override func updateLayer() {
    layer?.backgroundColor = AccountPanelPalette.canvas.cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

private final class AccountPanelSurfaceView: NSView {
  private let fillColor: NSColor

  init(color: NSColor) {
    self.fillColor = color
    super.init(frame: .zero)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override func updateLayer() {
    layer?.backgroundColor = fillColor.cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

// MARK: - Custom Header Bar

@MainActor
private final class AccountPanelHeaderView: NSView {
  private let sourceTitle: String
  private let onBack: () -> Void
  private let onForward: () -> Void
  private let onReloadOrStop: () -> Void
  private let onClose: () -> Void

  private let backButton: AccountPanelIconButton
  private let forwardButton: AccountPanelIconButton
  private let reloadButton: AccountPanelIconButton
  private let closeButton: AccountPanelCloseButton

  private let originPill = AccountPanelOriginPill()
  private let sessionBadge = AccountPanelTagPill(text: "官方隔离会话")
  private let hairline = AccountPanelSurfaceView(color: AccountPanelPalette.line)
  private let progressTrack = NSView()
  private let progressFill = AccountPanelSurfaceView(color: AccountPanelPalette.accent)
  private var progressWidthConstraint: NSLayoutConstraint?

  private var lastProgress: Double = 0
  private var lastLoading: Bool = false

  init(
    sourceTitle: String,
    onBack: @escaping () -> Void,
    onForward: @escaping () -> Void,
    onReloadOrStop: @escaping () -> Void,
    onClose: @escaping () -> Void
  ) {
    self.sourceTitle = sourceTitle
    self.onBack = onBack
    self.onForward = onForward
    self.onReloadOrStop = onReloadOrStop
    self.onClose = onClose

    self.backButton = AccountPanelIconButton(
      symbolName: "chevron.left",
      accessibilityLabel: "后退",
      action: onBack
    )
    self.forwardButton = AccountPanelIconButton(
      symbolName: "chevron.right",
      accessibilityLabel: "前进",
      action: onForward
    )
    self.reloadButton = AccountPanelIconButton(
      symbolName: "arrow.clockwise",
      accessibilityLabel: "重新加载",
      action: onReloadOrStop
    )
    self.closeButton = AccountPanelCloseButton(action: onClose)

    super.init(frame: .zero)
    wantsLayer = true
    setupLayout()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override var mouseDownCanMoveWindow: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = AccountPanelPalette.rail.cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
    originPill.needsDisplay = true
    sessionBadge.needsDisplay = true
    hairline.needsDisplay = true
    progressFill.needsDisplay = true
  }

  override func layout() {
    super.layout()
    updateProgressBarWidth(animated: false)
  }

  func apply(
    security: AccountPanelSecurityState,
    fullOriginTooltip: String,
    canGoBack: Bool,
    canGoForward: Bool,
    isLoading: Bool,
    progress: Double
  ) {
    backButton.isEnabled = canGoBack
    forwardButton.isEnabled = canGoForward
    reloadButton.updateSymbol(
      isLoading ? "xmark" : "arrow.clockwise",
      accessibilityLabel: isLoading ? "停止加载" : "重新加载"
    )
    originPill.apply(sourceTitle: sourceTitle, security: security, tooltip: fullOriginTooltip)

    lastLoading = isLoading
    lastProgress = min(max(progress, 0.0), 1.0)
    updateProgressBarWidth(animated: true)
  }

  private func setupLayout() {
    let navStack = NSStackView(views: [backButton, forwardButton, reloadButton])
    navStack.orientation = .horizontal
    navStack.alignment = .centerY
    navStack.spacing = 4
    navStack.translatesAutoresizingMaskIntoConstraints = false

    originPill.translatesAutoresizingMaskIntoConstraints = false
    sessionBadge.translatesAutoresizingMaskIntoConstraints = false
    closeButton.translatesAutoresizingMaskIntoConstraints = false
    hairline.translatesAutoresizingMaskIntoConstraints = false

    progressTrack.translatesAutoresizingMaskIntoConstraints = false
    progressTrack.wantsLayer = true
    progressTrack.layer?.masksToBounds = true

    progressFill.translatesAutoresizingMaskIntoConstraints = false
    progressTrack.addSubview(progressFill)

    let widthConstraint = progressFill.widthAnchor.constraint(equalToConstant: 0)
    self.progressWidthConstraint = widthConstraint

    addSubview(navStack)
    addSubview(originPill)
    addSubview(sessionBadge)
    addSubview(closeButton)
    addSubview(hairline)
    addSubview(progressTrack)

    originPill.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    originPill.setContentHuggingPriority(.defaultLow, for: .horizontal)
    sessionBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
    closeButton.setContentCompressionResistancePriority(.required, for: .horizontal)

    NSLayoutConstraint.activate([
      // Leave room on the left for standard macOS window traffic lights.
      navStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 78),
      navStack.centerYAnchor.constraint(equalTo: centerYAnchor),

      originPill.leadingAnchor.constraint(equalTo: navStack.trailingAnchor, constant: 12),
      originPill.centerYAnchor.constraint(equalTo: centerYAnchor),
      originPill.heightAnchor.constraint(equalToConstant: 32),
      originPill.trailingAnchor.constraint(lessThanOrEqualTo: sessionBadge.leadingAnchor, constant: -10),

      sessionBadge.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -10),
      sessionBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
      sessionBadge.heightAnchor.constraint(equalToConstant: 24),

      closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      closeButton.heightAnchor.constraint(equalToConstant: 30),

      hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
      hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
      hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
      hairline.heightAnchor.constraint(equalToConstant: 1),

      progressTrack.leadingAnchor.constraint(equalTo: leadingAnchor),
      progressTrack.trailingAnchor.constraint(equalTo: trailingAnchor),
      progressTrack.bottomAnchor.constraint(equalTo: bottomAnchor),
      progressTrack.heightAnchor.constraint(equalToConstant: 2),

      progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
      progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
      progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
      widthConstraint,
    ])
  }

  private func updateProgressBarWidth(animated: Bool) {
    let targetWidth = lastLoading ? max(bounds.width * CGFloat(lastProgress), 16) : 0
    let targetAlpha: CGFloat = lastLoading ? 1.0 : 0.0
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    if !animated || reduceMotion {
      progressWidthConstraint?.constant = targetWidth
      progressTrack.alphaValue = targetAlpha
      return
    }

    NSAnimationContext.runAnimationGroup { context in
      context.duration = lastLoading ? 0.16 : 0.22
      context.allowsImplicitAnimation = true
      progressWidthConstraint?.animator().constant = targetWidth
      progressTrack.animator().alphaValue = targetAlpha
    }
  }
}

// MARK: - Origin & HTTPS Verification Pill

@MainActor
private final class AccountPanelOriginPill: NSView {
  private let lockIconView = NSImageView()
  private let titleField = NSTextField(labelWithString: "")
  private let separatorDot = NSTextField(labelWithString: "·")
  private let hostField = NSTextField(labelWithString: "")
  private let schemeBadge = NSTextField(labelWithString: "")
  private let schemeContainer = NSView()

  private var currentSecurity: AccountPanelSecurityState = .connecting

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    setupViews()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override var mouseDownCanMoveWindow: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = AccountPanelPalette.panel.cgColor
    layer?.cornerRadius = 10
    layer?.borderWidth = 1
    layer?.borderColor = AccountPanelPalette.line.cgColor
    updateBadgeSurface()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
    updateBadgeSurface()
  }

  func apply(sourceTitle: String, security: AccountPanelSecurityState, tooltip: String) {
    currentSecurity = security
    toolTip = tooltip
    titleField.stringValue = sourceTitle

    let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
    switch security {
    case .connecting:
      lockIconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: "正在连接")?
        .withSymbolConfiguration(symbolConfig)
      lockIconView.contentTintColor = AccountPanelPalette.muted
      hostField.stringValue = "正在连接官方页面…"
      hostField.textColor = AccountPanelPalette.muted
      schemeBadge.stringValue = "准备中"
      schemeBadge.textColor = AccountPanelPalette.muted
      schemeContainer.isHidden = false

    case .verifiedHttps(let host):
      lockIconView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "HTTPS 加密连接")?
        .withSymbolConfiguration(symbolConfig)
      lockIconView.contentTintColor = AccountPanelPalette.accent
      hostField.stringValue = host
      hostField.textColor = AccountPanelPalette.ink
      schemeBadge.stringValue = "HTTPS"
      schemeBadge.textColor = AccountPanelPalette.accentInk
      schemeContainer.isHidden = false

    case .loadingHttps(let host):
      lockIconView.image = NSImage(systemSymbolName: "lock", accessibilityDescription: "HTTPS 加载中")?
        .withSymbolConfiguration(symbolConfig)
      lockIconView.contentTintColor = AccountPanelPalette.accent
      hostField.stringValue = host
      hostField.textColor = AccountPanelPalette.ink
      schemeBadge.stringValue = "HTTPS"
      schemeBadge.textColor = AccountPanelPalette.accentInk
      schemeContainer.isHidden = false

    case .mixedContentHttps(let host):
      lockIconView.image = NSImage(
        systemSymbolName: "exclamationmark.shield",
        accessibilityDescription: "HTTPS 页面包含非加密资源"
      )?.withSymbolConfiguration(symbolConfig)
      lockIconView.contentTintColor = AccountPanelPalette.accentWarm
      hostField.stringValue = host
      hostField.textColor = AccountPanelPalette.ink
      schemeBadge.stringValue = "混合资源"
      schemeBadge.textColor = AccountPanelPalette.accentWarm
      schemeContainer.isHidden = false

    case .nonHttps(let label):
      lockIconView.image = NSImage(
        systemSymbolName: "exclamationmark.triangle.fill",
        accessibilityDescription: "非 HTTPS 连接"
      )?.withSymbolConfiguration(symbolConfig)
      lockIconView.contentTintColor = AccountPanelPalette.accentWarm
      hostField.stringValue = label
      hostField.textColor = AccountPanelPalette.accentWarm
      schemeBadge.stringValue = "非 HTTPS"
      schemeBadge.textColor = AccountPanelPalette.accentWarm
      schemeContainer.isHidden = false
    }

    updateBadgeSurface()
  }

  private func updateBadgeSurface() {
    schemeContainer.wantsLayer = true
    schemeContainer.layer?.cornerRadius = 5
    effectiveAppearance.performAsCurrentDrawingAppearance {
      switch currentSecurity {
      case .verifiedHttps, .loadingHttps:
        schemeContainer.layer?.backgroundColor = AccountPanelPalette.accentSoft.cgColor
      case .mixedContentHttps, .nonHttps:
        schemeContainer.layer?.backgroundColor = AccountPanelPalette.accentWarmSoft.cgColor
      case .connecting:
        schemeContainer.layer?.backgroundColor = AccountPanelPalette.panelMuted.cgColor
      }
    }
  }

  private func setupViews() {
    lockIconView.translatesAutoresizingMaskIntoConstraints = false
    lockIconView.imageScaling = .scaleProportionallyDown

    titleField.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    titleField.textColor = AccountPanelPalette.ink
    titleField.lineBreakMode = .byTruncatingTail
    titleField.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

    separatorDot.font = NSFont.systemFont(ofSize: 12, weight: .medium)
    separatorDot.textColor = AccountPanelPalette.subtle
    separatorDot.setContentCompressionResistancePriority(.required, for: .horizontal)

    hostField.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium)
    hostField.textColor = AccountPanelPalette.muted
    hostField.lineBreakMode = .byTruncatingMiddle
    hostField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    schemeBadge.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
    schemeBadge.translatesAutoresizingMaskIntoConstraints = false
    schemeBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

    schemeContainer.translatesAutoresizingMaskIntoConstraints = false
    schemeContainer.wantsLayer = true
    schemeContainer.addSubview(schemeBadge)
    NSLayoutConstraint.activate([
      schemeBadge.leadingAnchor.constraint(equalTo: schemeContainer.leadingAnchor, constant: 6),
      schemeBadge.trailingAnchor.constraint(equalTo: schemeContainer.trailingAnchor, constant: -6),
      schemeBadge.topAnchor.constraint(equalTo: schemeContainer.topAnchor, constant: 2),
      schemeBadge.bottomAnchor.constraint(equalTo: schemeContainer.bottomAnchor, constant: -2),
    ])

    let stack = NSStackView(views: [lockIconView, titleField, separatorDot, hostField, schemeContainer])
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false

    addSubview(stack)
    NSLayoutConstraint.activate([
      lockIconView.widthAnchor.constraint(equalToConstant: 14),
      lockIconView.heightAnchor.constraint(equalToConstant: 14),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }
}

// MARK: - Tag Pill & Tactile Header Buttons

@MainActor
private final class AccountPanelTagPill: NSView {
  private let label: NSTextField

  init(text: String) {
    self.label = NSTextField(labelWithString: text)
    super.init(frame: .zero)
    wantsLayer = true

    label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
    label.textColor = AccountPanelPalette.accentInk
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)

    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override var mouseDownCanMoveWindow: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = AccountPanelPalette.accentSoft.cgColor
    layer?.cornerRadius = 12
    layer?.borderWidth = 1
    layer?.borderColor = AccountPanelPalette.accent.withAlphaComponent(0.22).cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

@MainActor
private final class AccountPanelIconButton: NSButton {
  private let tapAction: () -> Void
  private var isHovered = false
  private var trackingAreaRef: NSTrackingArea?

  init(symbolName: String, accessibilityLabel: String, action: @escaping () -> Void) {
    self.tapAction = action
    super.init(frame: .zero)
    isBordered = false
    bezelStyle = .regularSquare
    imagePosition = .imageOnly
    wantsLayer = true
    target = self
    self.action = #selector(handleTap)
    updateSymbol(symbolName, accessibilityLabel: accessibilityLabel)

    translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: 28),
      heightAnchor.constraint(equalToConstant: 28),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override var isEnabled: Bool {
    didSet {
      needsDisplay = true
      updateColors()
    }
  }

  func updateSymbol(_ symbolName: String, accessibilityLabel: String) {
    let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
    image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabel)?
      .withSymbolConfiguration(config)
    toolTip = accessibilityLabel
    setAccessibilityLabel(accessibilityLabel)
    updateColors()
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = trackingAreaRef {
      removeTrackingArea(existing)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingAreaRef = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    needsDisplay = true
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    needsDisplay = true
  }

  override func updateLayer() {
    layer?.cornerRadius = 8
    layer?.backgroundColor = (isHovered && isEnabled)
      ? AccountPanelPalette.panelHover.cgColor
      : NSColor.clear.cgColor
    updateColors()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  private func updateColors() {
    contentTintColor = isEnabled ? AccountPanelPalette.ink : AccountPanelPalette.subtle
  }

  @objc private func handleTap() {
    tapAction()
  }
}

@MainActor
private final class AccountPanelCloseButton: NSButton {
  private let tapAction: () -> Void
  private var isHovered = false
  private var trackingAreaRef: NSTrackingArea?

  init(action: @escaping () -> Void) {
    self.tapAction = action
    super.init(frame: .zero)
    isBordered = false
    wantsLayer = true
    title = "关闭"
    font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    target = self
    self.action = #selector(handleTap)
    toolTip = "安全关闭官方网页窗口"
    setAccessibilityLabel("关闭官方网页窗口")
    translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
    ])
    applyTitleStyle()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override var intrinsicContentSize: NSSize {
    let base = super.intrinsicContentSize
    return NSSize(width: max(base.width + 20, 56), height: 30)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = trackingAreaRef {
      removeTrackingArea(existing)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingAreaRef = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    needsDisplay = true
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    needsDisplay = true
  }

  override func updateLayer() {
    layer?.cornerRadius = 9
    layer?.borderWidth = 1
    layer?.borderColor = (isHovered ? AccountPanelPalette.lineStrong : AccountPanelPalette.line).cgColor
    layer?.backgroundColor = (isHovered ? AccountPanelPalette.panelHover : AccountPanelPalette.panel).cgColor
    applyTitleStyle()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
    applyTitleStyle()
  }

  private func applyTitleStyle() {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
      .foregroundColor: AccountPanelPalette.ink,
      .paragraphStyle: paragraph,
    ]
    attributedTitle = NSAttributedString(string: "关闭", attributes: attrs)
  }

  @objc private func handleTap() {
    tapAction()
  }
}
