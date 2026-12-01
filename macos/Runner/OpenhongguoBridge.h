//
// OpenhongguoBridge.h
//
// macOS Runner 的桥接头：把 Go c-archive 静态库 libopenhongguo.a 的 C ABI
// 暴露给 Swift（经 SWIFT_OBJC_BRIDGING_HEADER）。
//
// 这 5 个函数由 SDK 的 bindings/windowspoc/main.go 导出，与 Windows 端
// openhongguo.dll 的导出表完全一致，darwin 上直接复用同一份 Go 源码。
// 静态库由 tool/build_macos_sdk.sh 生成到 macos/Frameworks/。
//
// 所有返回 char * 的函数，结果由调用方用 OHGFreeString 释放（Go 侧用
// C.CString 分配，不能交给 Swift 的 free）。
//

#ifndef OPENHONGGUO_BRIDGE_H_
#define OPENHONGGUO_BRIDGE_H_

#ifdef __cplusplus
extern "C" {
#endif

/// 版本串，形如 openhongguo-windows-poc/0.1 (go1.27.4, darwin/arm64)。
char *OHGVersion(void);

/// 创建客户端，返回 {"id":n} 或 {"error":{...}}。
char *OHGCreateClient(const char *profilePath, const char *configJSON);

/// 同步调用一个 SDK 方法，返回 {"result":...} 或 {"error":{...}}。
char *OHGCall(int client, const char *method, const char *argsJSON);

/// 释放客户端。
void OHGReleaseClient(int client);

/// 释放上面几个函数返回的字符串。
void OHGFreeString(char *s);

#ifdef __cplusplus
}
#endif

#endif  // OPENHONGGUO_BRIDGE_H_
