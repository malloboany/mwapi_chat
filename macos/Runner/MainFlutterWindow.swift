import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var voiceBridge: VoiceBridge?
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    WorkspaceBridge.register(flutterViewController.engine.binaryMessenger)
    voiceBridge = VoiceBridge(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
