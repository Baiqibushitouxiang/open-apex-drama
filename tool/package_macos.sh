#!/usr/bin/env bash
#
# 打 macOS 分发包：zip 内含 ApexDrama.app（universal），未签名分发。
#
# 为什么不用 Developer ID 签名 + 公证：
#   Apple Developer Program 是年费制（$99/年），本项目走免费分发。代价是
#   用户首次打开会被 Gatekeeper 拦下，必须手动清隔离标记或去「系统设置 →
#   隐私与安全性 → 仍要打开」。脚本会把这段说明写进 zip 里的使用说明。
#
# 产物：dist/ApexDrama-<版本>-macos-universal.zip
#   —— 文件名必须含 `macos`，update_service 按它挑当前平台的资产。
#
# 用法：
#   tool/package_macos.sh              # 先编 SDK 静态库再打包
#   SKIP_SDK=1 tool/package_macos.sh   # 复用已有的 macos/Frameworks/*.a
#
# 需要：Flutter（含 Xcode）、Go、Xcode 命令行工具。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP_NAME="ApexDrama"
BUNDLE="apexduanju.app"

if [ "${SKIP_SDK:-0}" != "1" ]; then
  ./tool/build_macos_sdk.sh
elif [ ! -f macos/Frameworks/libopenhongguo.a ]; then
  echo "错误：SKIP_SDK=1 但 macos/Frameworks/libopenhongguo.a 不存在" >&2
  exit 1
fi

VERSION="$(sed -n 's/^version: *//p' pubspec.yaml | head -1 | cut -d+ -f1)"
if [ -z "$VERSION" ]; then
  echo "错误：读不到 pubspec.yaml 的 version" >&2
  exit 1
fi
echo "==> 版本 $VERSION"

# CocoaPods < 1.12 生成的 xcconfig / 脚本里用的是 DT_TOOLCHAIN_DIR，新版
# Xcode（15+）拒绝求值，报 "DT_TOOLCHAIN_DIR cannot be used to evaluate ..."。
# 新版 CocoaPods 已修正，但不是所有机器都装得上；这里在 pod install 之后、
# xcodebuild 之前就地替换。Pods/ 不入库，所以补丁必须留在脚本里。
MACOS_DIR="$REPO_ROOT/macos"
if [ -d "$MACOS_DIR/Pods" ] && grep -rqs "DT_TOOLCHAIN_DIR" "$MACOS_DIR/Pods"; then
  echo "==> 修正 DT_TOOLCHAIN_DIR（CocoaPods 与新版 Xcode 的已知不兼容）"
  grep -rl "DT_TOOLCHAIN_DIR" "$MACOS_DIR/Pods" | while IFS= read -r f; do
    sed -i '' 's/DT_TOOLCHAIN_DIR/TOOLCHAIN_DIR/g' "$f"
  done
fi

echo "==> flutter build macos --release"
flutter build macos --release

APP="build/macos/Build/Products/Release/$BUNDLE"
if [ ! -d "$APP" ]; then
  echo "错误：找不到 $APP" >&2
  exit 1
fi

# universal 校验：x86_64 + arm64 都要在，否则半分发一半机器跑不起来。
ARCHS="$(lipo -archs "$APP/Contents/MacOS/apexduanju")"
echo "==> Runner 架构：$ARCHS"
case "$ARCHS" in
  *x86_64*arm64* | *arm64*x86_64*) ;;
  *)
    echo "错误：Runner 不是 universal（当前 $ARCHS），检查 ONLY_ACTIVE_ARCH / ARCHS" >&2
    exit 1
    ;;
esac

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# zip 里要放 .app 和使用说明两个顶层条目，且都从压缩包根开始，
# 所以把它们放进一个空目录、整目录打包（ditto 只接受单一 source）。
PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD"

cp -R "$APP" "$PAYLOAD/$APP_NAME.app"

# ad-hoc 签名：免费分发只能到这一步。签名覆盖整个 .app，内含的 Go 静态库
# 代码已经在主可执行文件里，不需要单独签。
echo "==> ad-hoc 签名"
codesign --force --deep --sign - "$PAYLOAD/$APP_NAME.app"

cat > "$PAYLOAD/使用说明.txt" <<'README'
ApexDrama（macOS）

安装
1. 把 ApexDrama.app 拖进「应用程序」文件夹。
2. 首次打开会被系统拦下（提示「无法验证开发者」或「已损坏」），
   因为本项目没有付费开发者证书、未做 Apple 公证。

首次打开的方法，任选一种：

方法一（推荐，最省事）——在「终端」里执行一行命令：
    xattr -dr com.apple.quarantine /Applications/ApexDrama.app
然后正常双击打开。

方法二——在 Finder 里右键点 ApexDrama.app → 打开 → 再点「打开」。
（macOS 15 起该路径可能被拦，此时用方法一或方法三。）

方法三——打开「系统设置 → 隐私与安全性」，在页面下方找到关于
ApexDrama 的提示，点「仍要打开」。

系统要求
macOS 13.0 或更高（Apple Silicon 与 Intel 均可）。

说明
本应用为非官方第三方客户端，仅供学习研究，请勿用于商业用途。
README

OUT_DIR="$REPO_ROOT/dist"
mkdir -p "$OUT_DIR"
ZIP="$OUT_DIR/ApexDrama-$VERSION-macos-universal.zip"
rm -f "$ZIP"

echo "==> 打包 $ZIP"
# ditto 保留资源分支与符号链接，zip 解出来才能正常双击。
# -c 打包、-k 用 zip 格式；源是 payload 目录，压缩包内即为
# ApexDrama.app/ 与 使用说明.txt/ 两个顶层条目。
ditto -c -k --sequesterRsrc "$PAYLOAD" "$ZIP"

echo
echo "完成：$ZIP"
ls -lh "$ZIP"
echo
echo "上传到 Release 时文件名必须保持 ApexDrama-$VERSION-macos-universal.zip，"
echo "应用内更新按名称里的 macos 挑选资产。"
