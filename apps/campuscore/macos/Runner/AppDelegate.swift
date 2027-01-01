import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var pendingDeepLinks: [String] = []

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    pendingDeepLinks.append(contentsOf: urls.map { $0.absoluteString })
    deliverPendingDeepLinks()
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    deliverPendingDeepLinks()
  }

  private func deliverPendingDeepLinks() {
    guard !pendingDeepLinks.isEmpty else { return }
    guard let controller = NSApplication.shared.windows.compactMap({
      $0.contentViewController as? FlutterViewController
    }).first else { return }
    let channel = FlutterMethodChannel(
      name: "app.campuscore/deep_links",
      binaryMessenger: controller.engine.binaryMessenger
    )
    for link in pendingDeepLinks {
      channel.invokeMethod("open", arguments: link)
    }
    pendingDeepLinks.removeAll()
  }
}
