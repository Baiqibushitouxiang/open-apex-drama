import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // openhongguo SDK 的 macOS 端：SDK 的 pubspec 没有 macos 平台，不会走
    // 插件注册，所以在这里手动注册 Runner 内实现的同名通道。
    OpenhongguoPlugin.register(with: flutterViewController.registrar(forPlugin: "OpenhongguoPlugin"))

    super.awakeFromNib()
  }
}
