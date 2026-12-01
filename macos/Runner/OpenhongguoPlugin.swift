import FlutterMacOS
import Foundation

/// openhongguo SDK 的 macOS 端实现，直接编进 Runner 可执行文件。
///
/// Dart 侧的 `package:openhongguo` 只认 MethodChannel 'dev.openhongguo/flutter'
/// 上的三个方法（createClient / call / releaseClient），不关心谁在对面。
/// Android 端是 gomobile 的 core.jar + libgojni.so，iOS 端是
/// OpenhongguoCore.xcframework，Windows 端是一个 C++ 插件 LoadLibrary 加载
/// openhongguo.dll。macOS 不走插件：SDK fork 的 pubspec 没有 macos 平台，
/// 这里的 Swift 直接实现同一个通道，把调用转给静态库 libopenhongguo.a
/// （Go c-archive 产物，见 tool/build_macos_sdk.sh）。
///
/// C ABI（与 Windows 端的 openhongguo.dll 同一份源码 bindings/windowspoc/main.go）：
///
///     char *OHGVersion(void);
///     char *OHGCreateClient(const char *profilePath, const char *configJSON);
///     char *OHGCall(int client, const char *method, const char *argsJSON);
///     void  OHGReleaseClient(int client);
///     void  OHGFreeString(char *s);
///
/// 返回值都是 JSON 字符串、由调用方用 OHGFreeString 释放：
/// `{"id":n}` / `{"result":…}` / `{"error":{code,message,retryable,retryAfterMs}}`。
/// Dart 端原样解码，所以这里不做任何改写。
///
/// 线程模型：OHGCall 是同步调用，内部覆盖 retryAttempts=3 + deviceResets=2 的
/// 最坏情况（约 5 分钟），绝不能落在主线程上；这里丢进并发队列执行，完成后
/// 回主线程应答。createClient / releaseClient 不发网络请求，主线程直接处理。
final class OpenhongguoPlugin: NSObject, FlutterPlugin {
  private static let channelName = "dev.openhongguo/flutter"

  private let channel: FlutterMethodChannel
  private let lock = NSLock()
  private var clients = Set<Int>()

  /// 调用队列：并发，每个 OHGCall 一个线程，与 Android 端每次调用一个
  /// goroutine、Windows 端固定大小 worker 池的并发度等价。
  private static let worker = DispatchQueue(
    label: "dev.openhongguo.call", qos: .userInitiated, attributes: .concurrent)

  init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName, binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(
      OpenhongguoPlugin(channel: channel), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "createClient":
      result(createClient(args))

    case "call":
      let id = args["client"] as? Int ?? 0
      let method = args["method"] as? String ?? ""
      let argsJSON = args["args"] as? String ?? "[]"
      lock.lock()
      let known = clients.contains(id)
      lock.unlock()
      guard known else {
        result(Self.releasedClientJSON)
        return
      }
      // 同步阻塞，必须离开主线程；应答回到主线程，与 Android 端
      // `main.post { result.success(out) }` 的语义一致。
      Self.worker.async {
        let out = Self.callSDK(id: id, method: method, argsJSON: argsJSON)
        DispatchQueue.main.async { result(out) }
      }

    case "releaseClient":
      let id = args["client"] as? Int ?? 0
      lock.lock()
      clients.remove(id)
      lock.unlock()
      OHGReleaseClient(Int32(id))
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func createClient(_ args: [String: Any]) -> String {
    let profile = args["profilePath"] as? String ?? Self.defaultProfilePath()
    let config = args["config"] as? String ?? ""
    let out = profile.withCString { path in
      config.withCString { cfg in
        // OHGCreateClient 返回的字符串用 OHGFreeString 释放（Go 侧 C.CString
        // 分配，不能交给 Swift 的 free）。
        guard let raw = OHGCreateClient(path, cfg) else { return "{}" as String }
        defer { OHGFreeString(raw) }
        return String(cString: raw)
      }
    }
    // 记账：只有 {"id":n} 才登记，错误形状（{"error":…}）不登记，
    // 后续 call 会落到「client was released」。
    if let id = Self.clientId(from: out) {
      lock.lock()
      clients.insert(id)
      lock.unlock()
    }
    return out
  }

  private static func callSDK(id: Int, method: String, argsJSON: String) -> String {
    method.withCString { m in
      argsJSON.withCString { a in
        guard let raw = OHGCall(Int32(id), m, a) else { return "{}" }
        defer { OHGFreeString(raw) }
        return String(cString: raw)
      }
    }
  }

  /// 从 `{"id":3}` 里取客户端编号。Go 的 json.Marshal 输出紧凑格式，
  /// 但这里按宽松解析做，避免依赖字段顺序。
  private static func clientId(from json: String) -> Int? {
    if let data = json.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let id = obj["id"] as? Int
    {
      return id
    }
    return nil
  }

  /// 设备档案默认位置：Application Support 下的独立目录。
  ///
  /// 与 Android 的 noBackupFilesDir 语义对齐——设备身份不该随备份迁移。
  /// iOS 端用的是同一套 applicationSupportDirectory + isExcludedFromBackup。
  private static func defaultProfilePath() -> String {
    let fm = FileManager.default
    let base =
      (try? fm.url(
        for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true))
      ?? URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support", isDirectory: true)
    let dir = base.appendingPathComponent("openhongguo", isDirectory: true)
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("anonymous.json").path
  }

  /// 与 Kotlin / C++ 两端同一句文案，Dart 端按错误码映射。
  private static let releasedClientJSON =
    #"{"error":{"code":"INVALID_OPTIONS","message":"openhongguo: client was released","retryable":false,"retryAfterMs":0}}"#
}
