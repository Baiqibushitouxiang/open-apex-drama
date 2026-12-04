# HEIC 回退：libheif / libde265 DLL 构建记录

`windows/heic_dlls/` 下的 DLL 随仓库分发（预编译产物，CI 与本机构建都直接
拷贝，无需重编）；升级 libheif/libde265 版本时按下方命令重编后替换。

## 库版本与来源

| 库 | 版本 | 来源 | 本地源码 |
| --- | --- | --- | --- |
| libde265 | v1.1.3 | github.com/strukturag/libde265 tag `v1.1.3` | `third_party-heic/libde265` |
| libheif | v1.23.2 | github.com/strukturag/libheif tag `v1.23.2` | `third_party-heic/libheif` |

说明：目标机实测的是 pillow-heif 轮子内置的 libheif 1.23.7 / libde265 1.1.3；
libheif 1.23.7 上游并无此 tag（1.23.2 为当前最新），属 pillow-heif 自行标记。
本项目使用上游 v1.23.2 + libde265 v1.1.3，解码能力与实测样本一致（HEVC/HEIC 静态图）。

## 构建工具链（本机）

- VS2022（`D:/APP/MVS2022`）自带 CMake：`Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe`
- MSVC x64（v143），产物为 MSVC ABI，依赖的 CRT 与应用其余部分一致（打包脚本已 app-local）。

## 构建命令

```bash
CMAKE="D:/APP/MVS2022/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe"

# libde265：只开解码器
cmake -S libde265 -B build-de265 -G "Visual Studio 17 2022" -A x64 \
  -DENABLE_SDL=OFF -DENABLE_ENCODER=OFF -DENABLE_DECODER=ON \
  -DENABLE_SHERLOCK265=OFF -DENABLE_INTERNAL_DEVELOPMENT_TOOLS=OFF \
  -DBUILD_SHARED_LIBS=ON -DBUILD_TESTING=OFF
cmake --build build-de265 --config Release -- /m

# libheif：libde265 内置，其余编解码器/示例/测试全关
# （inc/ 为合并头文件目录：libde265 源码头 + build-de265 生成的 de265-version.h）
cmake -S libheif -B build-heif -G "Visual Studio 17 2022" -A x64 \
  -DWITH_LIBDE265=ON -DLIBDE265_INCLUDE_DIR=inc \
  -DLIBDE265_LIBRARY=build-de265/libde265/Release/de265.lib \
  -DWITH_X265=OFF -DWITH_KVAZAAR=OFF -DWITH_AOM_DECODER=OFF -DWITH_AOM_ENCODER=OFF \
  -DWITH_DAV1D=OFF -DWITH_JPEG_DECODER=OFF -DWITH_JPEG_ENCODER=OFF \
  -DWITH_FFMPEG_DECODER=OFF -DWITH_OPENJPH_DECODER=OFF -DWITH_OPENJPH_ENCODER=OFF \
  -DWITH_LIBSHARPYUV=OFF -DWITH_UNCOMPRESSED_CODEC=OFF -DWITH_WEBCODECS=OFF \
  -DWITH_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCUMENTATION=OFF \
  -DWITH_GDK_PIXBUF=OFF -DENABLE_PLUGIN_LOADING=OFF -DBUILD_SHARED_LIBS=ON
cmake --build build-heif --config Release -- /m
```

产物：

- `build-de265/libde265/Release/libde265.dll`（约 368 KB）
- `build-heif/libheif/Release/heif.dll`（约 1.4 MB）

## heifshim.dll

Dart 不直接调 `heif.dll`：libheif 的 C API 都按值返回 `heif_error` 结构体，
Dart FFI 在 Windows AOT（release）下走该 ABI 会访问违例（JIT 下正常）。
`windows/heic_dlls/heifshim.c` 用 MSVC 把它摊平成 3 个平坦导出函数：
`heifshim_decode`（返回会话句柄）、`heifshim_copy_rgba`、`heifshim_release`。
源码随仓库分发，改动接口后按下式重编并替换 DLL（`inc/` 同上，另需 libheif
构建出的 `heif.lib` 导入库）：

```bat
call "<VS>\VC\Auxiliary\Build\vcvars64.bat"
cl /nologo /utf-8 /LD /O2 /I inc heifshim.c /link /DLL /OUT:heifshim.dll build-heif\libheif\Release\heif.lib
```

`/utf-8` 不能省：源码里有中文注释，MSVC 在中文系统上默认按 GBK 读源文件，
会错位吞掉换行、把下一行代码并进注释，报出一串与实际代码对不上的
「未声明的标识符」。

核对产物：`dumpbin /EXPORTS heifshim.dll` 应只有 `heifshim_decode`、
`heifshim_copy_rgba`、`heifshim_release` 三个导出。

`heif_context_read_from_memory_without_copy` 不拷贝输入：`heifshim_decode`
返回后到 `heifshim_release` 之前，调用方必须保持输入缓冲区有效（Dart 侧在
`finally` 里先 `release` 再释放缓冲区）。

## 依赖核对（dumpbin /DEPENDENTS 实测）

- `heif.dll`：`libde265.dll` + MSVCP140/VCRUNTIME140(_1) + UCRT（api-ms-win-crt-*，系统自带）。
- `libde265.dll`：仅 MSVC CRT + UCRT。
- `heifshim.dll`：仅 `heif.dll` + KERNEL32。
- 无 MinGW 运行时、无 x265/任何编码器依赖；解压即用，不依赖构建机 PATH。

## 许可

libheif 为 LGPL-3.0（部分子组件另有许可），libde265 为 LGPL-3.0，全文见
`windows/heic_dlls/licenses/`，README 致谢已列条目。HEVC 码流专利为已知事项：
仅解码、开源非商用分发的实践风险低，若转为营利性分发需重新评估。
