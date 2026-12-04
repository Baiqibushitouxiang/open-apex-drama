// heifshim：把 libheif 的 C API 摊平成「全平坦签名」，供 Dart FFI 调用。
//
// 为什么不直接调 heif.dll：libheif 的所有 C API 都按值返回 heif_error
// 结构体。Dart FFI 在 Windows AOT（release）下走结构体返回 ABI 会访问违例
// （JIT 下正常，极易漏测）。本文件用 MSVC 编译，把错误摊平成「会话句柄
// + int 返回码 + 错误消息缓冲」，只导出 3 个平坦函数。
//
// 构建命令见 tool/build_heic_dlls.md。只做解码，不含任何编码路径。
#include <libheif/heif.h>
#include <string.h>
#include <stdlib.h>
#include <stdint.h>

typedef struct ShimSession {
    heif_context* ctx;
    heif_image_handle* handle;
    heif_image* image;
    const uint8_t* plane;
    size_t stride;
    int width;
    int height;
} ShimSession;

__declspec(dllexport) void heifshim_release(uint64_t session);

static void set_err(char* errbuf, size_t cap, const char* msg) {
    if (errbuf && cap > 0) {
        strncpy_s(errbuf, cap, msg ? msg : "unknown", _TRUNCATE);
    }
}

// 解码内存中的 HEIF 文件，返回会话句柄；失败返回 0 并把原因写入 errbuf。
__declspec(dllexport) uint64_t heifshim_decode(
    const uint8_t* data, size_t size,
    int* out_width, int* out_height,
    char* errbuf, size_t errbuf_cap)
{
    ShimSession* s = (ShimSession*)calloc(1, sizeof(ShimSession));
    if (!s) { set_err(errbuf, errbuf_cap, "oom"); return 0; }

    struct heif_error err;
    s->ctx = heif_context_alloc();
    if (!s->ctx) { free(s); set_err(errbuf, errbuf_cap, "ctx alloc failed"); return 0; }

    err = heif_context_read_from_memory_without_copy(s->ctx, data, size, NULL);
    if (err.code) { set_err(errbuf, errbuf_cap, err.message); heifshim_release((uint64_t)(uintptr_t)s); return 0; }

    err = heif_context_get_primary_image_handle(s->ctx, &s->handle);
    if (err.code) { set_err(errbuf, errbuf_cap, err.message); heifshim_release((uint64_t)(uintptr_t)s); return 0; }

    err = heif_decode_image(s->handle, &s->image,
                            heif_colorspace_RGB, heif_chroma_interleaved_RGBA, NULL);
    if (err.code) { set_err(errbuf, errbuf_cap, err.message); heifshim_release((uint64_t)(uintptr_t)s); return 0; }

    s->width = heif_image_get_width(s->image, heif_channel_interleaved);
    s->height = heif_image_get_height(s->image, heif_channel_interleaved);
    size_t stride = 0;
    s->plane = heif_image_get_plane_readonly2(s->image, heif_channel_interleaved, &stride);
    if (!s->plane || s->width <= 0 || s->height <= 0 || stride < (size_t)s->width * 4) {
        set_err(errbuf, errbuf_cap, "invalid plane/size");
        heifshim_release((uint64_t)(uintptr_t)s);
        return 0;
    }
    s->stride = stride;
    if (out_width) *out_width = s->width;
    if (out_height) *out_height = s->height;
    return (uint64_t)(uintptr_t)s;
}

// 把解码结果按紧密排列的 RGBA 拷到调用方缓冲区。
__declspec(dllexport) int heifshim_copy_rgba(uint64_t session,
                                             uint8_t* dst, size_t dst_len)
{
    ShimSession* s = (ShimSession*)(uintptr_t)session;
    if (!s || !s->image) return -1;
    size_t row = (size_t)s->width * 4;
    size_t need = row * (size_t)s->height;
    if (dst_len < need) return -2;
    for (int y = 0; y < s->height; y++) {
        memcpy(dst + (size_t)y * row, s->plane + (size_t)y * s->stride, row);
    }
    return 0;
}

__declspec(dllexport) void heifshim_release(uint64_t session)
{
    ShimSession* s = (ShimSession*)(uintptr_t)session;
    if (!s) return;
    if (s->image) heif_image_release(s->image);
    if (s->handle) heif_image_handle_release(s->handle);
    if (s->ctx) heif_context_free(s->ctx);
    free(s);
}
