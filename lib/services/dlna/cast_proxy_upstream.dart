part of 'cast_proxy.dart';

/// 回源：把设备的请求换成官方 UA 发给视频 CDN，主地址失败换备用地址。
extension on CastProxyServer {
  /// 依次尝试候选地址；主地址失败时换备用地址。
  Future<HttpClientResponse> _openUpstream(
    HttpClient client,
    String userAgent,
    List<Uri> candidates,
    String? range, {
    bool requirePartial = false,
  }) async {
    Object? failure;
    for (final Uri uri in candidates) {
      try {
        return await _requestUpstream(
          client, userAgent, uri, range, requirePartial: requirePartial);
      } catch (error) {
        failure = error;
      }
    }
    throw CastUpstreamException(_describeFailure(failure));
  }

  Future<HttpClientResponse> _requestUpstream(
    HttpClient client,
    String userAgent,
    Uri uri,
    String? range, {
    required bool requirePartial,
  }) async {
    final HttpClientRequest request =
        await client.getUrl(uri).timeout(const Duration(seconds: 10));
    request.headers.set(HttpHeaders.userAgentHeader, userAgent);
    // 原样转发字节流，避免上游压缩后丢掉编码头导致电视无法解码。
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (range != null) {
      request.headers.set(HttpHeaders.rangeHeader, range);
    }
    final HttpClientResponse response =
        await request.close().timeout(const Duration(seconds: 15));
    final bool whole = response.statusCode == HttpStatus.ok && range == null;
    if (response.statusCode == HttpStatus.partialContent || whole) {
      return response;
    }
    final int status = response.statusCode;
    await response.listen((_) {}).cancel();
    if (status == HttpStatus.forbidden) {
      throw const CastUpstreamException('视频地址已过期，请结束投屏后重新开始');
    }
    throw CastUpstreamException('视频服务器返回了 HTTP $status');
  }


  int? _totalOf(HttpClientResponse response) {
    final List<String>? parts =
        response.headers[HttpHeaders.contentRangeHeader];
    final String? total = parts?.firstOrNull?.split('/').lastOrNull;
    return int.tryParse(total ?? '') ?? (response.contentLength >= 0 ? response.contentLength : null);
  }

  static String _describeFailure(Object? failure) => failure is CastUpstreamException
      ? failure.message
      : '无法连接视频服务器：$failure';
}
