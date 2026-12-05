part of 'cast_proxy.dart';

/// 加密流的转发：按电视的 Range 回源，流式解密后写出。
extension on CastProxyServer {
  /// 电视拿到的是一个长度、偏移都与原文件一致的普通 MP4。
  Future<void> _serveDecrypted(
    HttpRequest request,
    CastMedia media,
    CencLayout layout,
  ) async {
    final String? header = request.headers.value(HttpHeaders.rangeHeader);
    final ({int start, int end, bool valid}) range =
        parseRangeHeader(header, layout.total);
    final HttpResponse out = request.response;
    out.headers
      ..set(HttpHeaders.contentTypeHeader, 'video/mp4')
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    if (!range.valid) {
      out.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${layout.total}');
      await CastProxyServer._reply(out, HttpStatus.requestedRangeNotSatisfiable);
      return;
    }
    out.statusCode = header == null ? HttpStatus.ok : HttpStatus.partialContent;
    out.headers.set(HttpHeaders.contentLengthHeader, range.end - range.start + 1);
    if (header != null) {
      out.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes ${range.start}-${range.end}/${layout.total}',
      );
    }
    if (request.method == 'HEAD') {
      await out.close();
      return;
    }
    // 整个文件的请求不带 Range：规范允许服务器对 Range 请求回 200（整份），
    // 而回源侧只认 206；全量本来就是要整份，直接按普通请求拿。
    final bool whole = range.start == 0 && range.end == layout.total - 1;
    final HttpClientResponse response = _client == null
        ? throw const CastUpstreamException('投屏已结束')
        : await _openUpstream(
            _client!,
            _userAgent,
            CastProxyServer._candidates(media),
            whole ? null : 'bytes=${range.start}-${range.end}',
            requirePartial: !whole,
          );
    int offset = range.start;
    await for (final List<int> chunk in response) {
      final Uint8List bytes =
          chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      layout.apply(offset, bytes);
      offset += bytes.length;
      out.add(bytes);
      // 等设备取走这一块再回源下一块：对方暂停时不再白白消耗流量。
      await out.flush();
    }
    await out.close();
  }
}
