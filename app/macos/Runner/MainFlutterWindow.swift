import Cocoa
import FlutterMacOS

/// The device as an object on the desktop: no frame, see-through wherever Flutter draws nothing, with
/// the system's own shadow around the shape that is left. lib/desktop/desktop_window.dart drives it.
/// It can also fill the screen, in a space of its own like any other window. The system remembers the
/// small size meanwhile, and puts the window back.
class MainFlutterWindow: NSWindow, NSWindowDelegate {
  /// The shorter side may shrink to 250 points, the longer to 336. Any smaller, and an upright device
  /// has no room for YouTube's picture.
  private static let short: CGFloat = 250
  private static let long: CGFloat = 336

  override func awakeFromNib() {
    let controller = FlutterViewController()
    controller.backgroundColor = .clear
    contentViewController = controller

    styleMask = [.borderless, .closable, .miniaturizable, .resizable]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    // The position is remembered in the library.
    isRestorable = false
    // Windows without a title bar can fill the screen too, as long as they are resizable.
    collectionBehavior = [.managed, .fullScreenPrimary]
    minSize = NSSize(width: Self.short, height: Self.short)
    delegate = self
    setContentSize(startSize())
    center()

    // The Dart side makes it visible once it is dressed and in its place. If that never happens, a
    // window in the wrong place still beats none.
    alphaValue = 0
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
      self?.alphaValue = 1
    }

    RegisterGeneratedPlugins(registry: controller)

    super.awakeFromNib()
  }

  /// Within a quarter of the screen: half its height and half its width.
  private func startSize() -> NSSize {
    let size = NSSize(width: 512, height: 800)
    let room = NSScreen.main?.visibleFrame.size ?? size
    let quarter = min(room.height / 2 / size.height, room.width / 2 / size.width)
    let fit = min(1, max(quarter, Self.long / size.height))
    return NSSize(width: max(size.width * fit, Self.short), height: size.height * fit)
  }

  // Windows without a title bar refuse all of the following unless told otherwise.

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }

  override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    switch menuItem.action {
    case #selector(performClose(_:)): return true
    case #selector(performMiniaturize(_:)): return !fillsScreen
    case #selector(toggleFullScreen(_:)):
      menuItem.title = fillsScreen ? "Exit Full Screen" : "Enter Full Screen"
      return true
    // Dragging the edges makes it larger. Zooming would be neither the one size nor the other.
    case #selector(performZoom(_:)): return true
    default: return super.validateMenuItem(menuItem)
    }
  }

  override func performClose(_ sender: Any?) { close() }
  override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
  override func performZoom(_ sender: Any?) { toggleFullScreen(sender) }

  // Filling the screen

  private var fillsScreen: Bool { styleMask.contains(.fullScreen) }

  private var lastToggle: TimeInterval = 0

  /// Later, because the window waits for Flutter's next picture, and Flutter is still busy when it
  /// was the one to ask.
  /// Ctrl+Cmd+F reaches Flutter first (lib/device/device_keys.dart), and the menu only where Flutter
  /// does not have the keyboard, as in YouTube's page. Should both ever answer, once is enough.
  override func toggleFullScreen(_ sender: Any?) {
    let now = ProcessInfo.processInfo.systemUptime
    if now - lastToggle < 0.4 { return }
    lastToggle = now
    DispatchQueue.main.async { [weak self] in self?.reallyToggleFullScreen(sender) }
  }

  private func reallyToggleFullScreen(_ sender: Any?) { super.toggleFullScreen(sender) }

  func windowWillEnterFullScreen(_ notification: Notification) { hasShadow = false }

  func windowDidExitFullScreen(_ notification: Notification) {
    hasShadow = true
    recastShadow()
  }

  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    hasShadow = true
    recastShadow()
  }

  /// The system keeps the release of the button to itself, and Flutter would think it is still down.
  override func performDrag(with event: NSEvent) {
    super.performDrag(with: event)
    let up = NSEvent.mouseEvent(
      with: .leftMouseUp, location: event.locationInWindow, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber, context: nil,
      eventNumber: event.eventNumber, clickCount: 1, pressure: 0)
    if let up = up { NSApp.postEvent(up, atStart: false) }
  }

  // The shadow is cast by the picture, which arrives a little after the window has its size.

  private func recastShadow() {
    for delay in [0.05, 0.4] {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        self?.invalidateShadow()
      }
    }
  }

  func windowDidResize(_ notification: Notification) { recastShadow() }
  func windowDidBecomeKey(_ notification: Notification) { recastShadow() }
  func windowDidDeminiaturize(_ notification: Notification) { recastShadow() }

  /// A small device may be tall or wide, but not small both ways.
  func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
    if fillsScreen || max(size.width, size.height) >= Self.long { return size }
    return frame.width >= frame.height
      ? NSSize(width: Self.long, height: size.height)
      : NSSize(width: size.width, height: Self.long)
  }
}
