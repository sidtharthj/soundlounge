import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  /// Playing on from the menu bar only hides the window, which does not count as closing it.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  /// A click on the Dock icon brings back a hidden window.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows visible: Bool
  ) -> Bool {
    if !visible, let window = mainFlutterWindow {
      if window.isMiniaturized { window.deminiaturize(nil) }
      window.makeKeyAndOrderFront(nil)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
