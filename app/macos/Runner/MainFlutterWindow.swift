import Cocoa
import FlutterMacOS

/// The device as an object on the desktop: no frame, see-through wherever Flutter draws nothing, with
/// the system's own shadow around the shape that is left. lib/desktop/desktop_window.dart drives it.
class MainFlutterWindow: NSWindow, NSWindowDelegate {
  /// The shorter side may shrink to 260 points, the longer to 400. Any smaller, and an upright device
  /// has no room for YouTube's picture.
  private static let short: CGFloat = 260
  private static let long: CGFloat = 400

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
    // Zooming to full screen makes no sense for an object.
    collectionBehavior = [.managed, .fullScreenNone]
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
    return NSSize(width: size.width * fit, height: size.height * fit)
  }

  // Windows without a title bar refuse all of the following unless told otherwise.

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }

  override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    switch menuItem.action {
    case #selector(performClose(_:)), #selector(performMiniaturize(_:)): return true
    default: return super.validateMenuItem(menuItem)
    }
  }

  override func performClose(_ sender: Any?) { close() }
  override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }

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
    if max(size.width, size.height) >= Self.long { return size }
    return frame.width >= frame.height
      ? NSSize(width: Self.long, height: size.height)
      : NSSize(width: size.width, height: Self.long)
  }
}
