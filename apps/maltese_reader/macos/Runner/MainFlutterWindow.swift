import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    let contentRect = NSRect(x: 0, y: 0, width: 1360, height: 860)
    self.setFrame(self.frameRect(forContentRect: contentRect), display: true)
    self.center()
    self.title = "The Maltese Falcon — flutter_slug GPU Reader"

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
