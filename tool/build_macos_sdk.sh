#!/usr/bin/env bash
#
# 把 openhongguo Go SDK 编成 macOS 的 universal 静态库
# macos/Frameworks/libopenhongguo.a，供 Runner 直接链接。
#
# 为什么要静态库而不是 dylib：
#   - 静态库链进 Runner 可执行文件，签名只需覆盖 .app 本身。dylib 是独立
#     二进制，未签名分发时还要处理 embed 路径与 hardened runtime，最容易
#     在「拿不到开发者证书、只能让用户清隔离标记」的分发方式下出问题。
#   - SDK 的 iOS 端本来就是 gomobile 出的静态 framework
#     （openhongguo.podspec 的 s.static_framework = true），darwin 上
#     c-archive 的路径是经过验证的。
#
# 导出的是 bindings/windowspoc/main.go 里那 5 个 OHG* 符号——纯 Go +
# 标准库 cgo，与平台无关，darwin 直接复用，不改 SDK 源码。
#
# 用法：
#   tool/build_macos_sdk.sh              # 用 SDK 仓库的当前检出
#   OHG_SDK_DIR=/path/to/sdk tool/build_macos_sdk.sh
#   OHG_REF=32346e0 tool/build_macos_sdk.sh   # 检出指定 commit（CI 用）
#
# 需要：Go 1.22+、Xcode 命令行工具（clang、lipo）。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/macos/Frameworks"
OUT_LIB="$OUT_DIR/libopenhongguo.a"

# 与 pubspec.yaml 里 openhongguo 的 git 依赖 ref 保持一致。
OHG_REF="${OHG_REF:-32346e0}"
OHG_SDK_DIR="${OHG_SDK_DIR:-}"

GO="${GO:-go}"
if ! command -v "$GO" >/dev/null 2>&1; then
  echo "错误：找不到 go。请安装 Go 1.22+ 或设置 GO 环境变量指向可执行文件。" >&2
  exit 1
fi

# 交叉编译/多架构必须开 cgo（c-archive 依赖外部链接器）。
export CGO_ENABLED=1

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -z "$OHG_SDK_DIR" ]; then
  OHG_SDK_DIR="$WORK/openhongguo"
  echo "==> 克隆 SDK（ref=${OHG_REF}）"
  # 不带 --filter 的浅克隆拿不到指定 commit 的历史，这里用完整 clone 后检出，
  # 仓库不大（不含预编译原生库时约 20MB）。
  git clone --quiet https://github.com/Sxuan-Coder/openhongguo.git "$OHG_SDK_DIR"
  git -C "$OHG_SDK_DIR" checkout --quiet "$OHG_REF"
fi

if [ ! -f "$OHG_SDK_DIR/bindings/windowspoc/main.go" ]; then
  echo "错误：$OHG_SDK_DIR 不是预期的 openhongguo 检出（缺 bindings/windowspoc/main.go）" >&2
  exit 1
fi

echo "==> SDK 版本：$(git -C "$OHG_SDK_DIR" rev-parse --short HEAD 2>/dev/null || echo '未知')"
echo "==> Go：$($GO version)"

mkdir -p "$OUT_DIR"
BUILD="$WORK/build"
mkdir -p "$BUILD"

for arch in amd64 arm64; do
  echo "==> 编译 darwin/$arch (c-archive)"
  (
    cd "$OHG_SDK_DIR/bindings/windowspoc"
    CGO_ENABLED=1 GOOS=darwin GOARCH="$arch" \
      "$GO" build \
        -buildmode=c-archive \
        -trimpath \
        -ldflags="-s -w" \
        -o "$BUILD/libopenhongguo-$arch.a" .
  )
done

echo "==> lipo 合并为 universal"
lipo -create \
  "$BUILD/libopenhongguo-amd64.a" \
  "$BUILD/libopenhongguo-arm64.a" \
  -output "$OUT_LIB"

# 头文件只用于参考（Swift 侧走隐式声明，不需要 import）。两个架构的
# 导出表一致，留 amd64 那份即可。
cp "$BUILD/libopenhongguo-amd64.h" "$OUT_DIR/libopenhongguo.h"

echo "==> 校验导出符号"
missing=0
for sym in _OHGVersion _OHGCreateClient _OHGCall _OHGReleaseClient _OHGFreeString; do
  if ! nm -gU "$OUT_LIB" 2>/dev/null | grep -q " T $sym\$"; then
    echo "  缺少符号：$sym" >&2
    missing=1
  fi
done
if [ "$missing" -ne 0 ]; then
  echo "错误：静态库导出不全" >&2
  exit 1
fi

echo
echo "完成：$OUT_LIB"
lipo -info "$OUT_LIB"
ls -lh "$OUT_LIB"
