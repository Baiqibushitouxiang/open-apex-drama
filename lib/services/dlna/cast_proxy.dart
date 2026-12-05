import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'cast_media.dart';
import 'cast_token.dart';
import 'cenc/cenc_layout.dart';
import 'cenc/cenc_media.dart';
import 'cenc/mp4_boxes.dart';
import 'lan_host.dart';
import 'mp4_range.dart';

part 'cast_proxy_cenc.dart';

/// 回源失败：地址过期（403）、网络不通等。带上可展示的原因。
class CastUpstreamException implements Exception {
  const CastUpstreamException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 本机上的投屏转发服务：电视从 `http://<局域网IP>:<端口>/cast/<token>` 拉流。
///
/// 为什么必须有它：
/// - 视频 CDN 只认官方客户端 UA，电视自己的 UA 会被拒绝，本机代为回源；
/// - 加密剧在电视上解不了，本机按 Range 回源后边解密边转发（见 cenc/）。
///
/// 只放行随机 token 路径；每次 [start] 换一个 token，停止即关闭端口。
class CastProxyServer {
  CastProxyServer({this.addressResolver, HttpClient? client})
      : _clientFactory = client == null ? null : (() => client);

  /// 仅用于测试注入局域网地址（默认按目标设备探测本机出口地址）。
  final Future<String?> Function()? addressResolver;
  final HttpClient Function()? _clientFactory;

  HttpServer? _server;
  HttpClient? _client;
  CastMedia? _media;
  String? _token;
  String _userAgent = '';
  CencLayout? _layout;

  /// 最近一次回源失败的原因；成功一次后清空。控制端据此提示用户。
  String? lastError;

  /// 启动序号：[start] 途中有多个 await，[stop] 可能插在中间。每一步回来
  /// 都对一下序号，对不上就把自己刚开的监听关掉，不留下没人管的端口。
  int _session = 0;

  bool get isRunning => _server != null;

  /// 启动转发并返回可交给电视的本地地址。
  ///
  /// [towardHost] 是电视的地址，用来判断本机在局域网里的出口 IP。
  /// 加密流在这里就把 `moov` 取回并校验，结构不认识时直接抛 [StateError]，
  /// 不让电视去拉一个注定失败的地址。
  Future<String> start({
    required CastMedia media,
    required String userAgent,
    String? towardHost,
  }) async {
    await stop();
    final int session = _session;
    final String? host =
        await (addressResolver?.call() ?? resolveLanHost(towardHost));
    if (session != _session) {
      throw StateError('投屏已取消');
    }
    if (host == null) {
      throw StateError('未连接到局域网，请先连接与电视相同的 Wi-Fi');
    }
    _userAgent = userAgent;
    _media = media;
    _token = castToken();
    lastError = null;
    _layout = null;
    _client = (_clientFactory ?? HttpClient.new)()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 2)
      ..autoUncompress = false;
    try {
      if (media.encrypted) {
        _layout = await loadCencLayout(
          fetch: rangeFetch,
          key: _decodeKey(media.contentKeyHex),
        );
      }
      if (session != _session) {
        throw StateError('投屏已取消');
      }
      final HttpServer server =
          await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server = server;
      server.listen((HttpRequest request) {
        unawaited(_handle(request).catchError((Object error) {
          lastError = '转发中断：$error';
        }));
      });
      return 'http://$host:${server.port}/cast/$_token.${media.extension}';
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  Future<void> stop() async {
    ++_session;
    _token = null;
    _media = null;
    _layout = null;
    final HttpServer? server = _server;
    final HttpClient? client = _client;
    _server = null;
    _client = null;
    client?.close(force: true);
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {
        // 已关闭 / 端口已释放，无需处理。
      }
    }
  }

  /// 按 Range 回源并读完整段：给布局加载用。
  Future<RangeChunk> rangeFetch(int start, int end) async {
    final HttpClientResponse response = await _openUpstream(
      _candidates(_media!),
      'bytes=$start-$end',
      requirePartial: true,
    );
    final BytesBuilder buffer = BytesBuilder(copy: true);
    await for (final List<int> chunk in response) {
      buffer.add(chunk);
    }
    return RangeChunk(
      buffer.takeBytes(),
      _totalOf(response) ?? end + 1,
    );
  }

  Future<void> _handle(HttpRequest request) async {
    final CastMedia? media = _media;
    final String? token = _token;
    final String method = request.method;
    if (media == null ||
        token == null ||
        _client == null ||
        !isCastPath(request.uri.path, token) ||
        (method != 'GET' && method != 'HEAD')) {
      await _reply(request.response, HttpStatus.notFound);
      return;
    }
    final CencLayout? layout = _layout;
    lastError = null;
    try {
      if (layout != null) {
        await _serveDecrypted(request, media, layout);
      } else {
        await _relay(request, media);
      }
    } on CastUpstreamException catch (error) {
      lastError = error.message;
      await _recover(request.response);
    } catch (error) {
      lastError = '转发中断：$error';
      await _recover(request.response);
    }
  }

  /// 明文流：原样转发字节，只注入官方 UA 并透传 Range。
  Future<void> _relay(HttpRequest request, CastMedia media) async {
    final HttpClientResponse response = await _openUpstream(
      _candidates(media),
      request.headers.value(HttpHeaders.rangeHeader),
    );
    final HttpResponse out = request.response;
    out.statusCode = response.statusCode;
    for (final String name in _forwardHeaders) {
      final String? value = response.headers.value(name);
      if (value != null) {
        out.headers.set(name, value);
      }
    }
    if (request.method == 'HEAD') {
      await response.listen((_) {}).cancel();
      await out.close();
      return;
    }
    // 电视中途断开：关掉上游，不影响下一次请求。
    final StreamSubscription<List<int>> subscription = response.listen(
      (List<int> chunk) {
        try {
          out.add(chunk);
        } catch (_) {
          // 设备中途断开：响应已关闭，关掉上游即可（见下方 out.done）。
        }
      },
      onError: (Object error) {
        lastError = '转发中断：$error';
        unawaited(out.close().catchError((Object _) {}));
      },
      onDone: () => unawaited(out.close().catchError((Object _) {})),
    );
    unawaited(out.done.whenComplete(subscription.cancel).catchError((Object _) {}));
  }

  /// 依次尝试候选地址；主地址失败时换备用地址。
  Future<HttpClientResponse> _openUpstream(
    List<Uri> candidates,
    String? range, {
    bool requirePartial = false,
  }) async {
    Object? failure;
    for (final Uri uri in candidates) {
      try {
        return await _requestUpstream(uri, range, requirePartial: requirePartial);
      } catch (error) {
        failure = error;
      }
    }
    throw CastUpstreamException(_describeFailure(failure));
  }

  Future<HttpClientResponse> _requestUpstream(
    Uri uri,
    String? range, {
    required bool requirePartial,
  }) async {
    final HttpClientRequest request =
        await _client!.getUrl(uri).timeout(const Duration(seconds: 10));
    request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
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

  static List<Uri> _candidates(CastMedia media) => <Uri>[
        media.upstream,
        if (media.backupUpstream != null) media.backupUpstream!,
      ];

  int? _totalOf(HttpClientResponse response) {
    final List<String>? parts =
        response.headers[HttpHeaders.contentRangeHeader];
    final String? total = parts?.firstOrNull?.split('/').lastOrNull;
    return int.tryParse(total ?? '') ?? (response.contentLength >= 0 ? response.contentLength : null);
  }

  static String _describeFailure(Object? failure) => failure is CastUpstreamException
      ? failure.message
      : '无法连接视频服务器：$failure';

  /// 回源失败时尽力回一个 502；响应已经开始写出就放弃。
  static Future<void> _recover(HttpResponse response) async {
    try {
      await _reply(response, HttpStatus.badGateway);
    } catch (_) {
      // 响应已开始写出，无法再改状态码。
    }
  }

  static Future<void> _reply(HttpResponse response, int status) async {
    response.statusCode = status;
    await response.close();
  }

  static const List<String> _forwardHeaders = <String>[
    HttpHeaders.contentTypeHeader,
    HttpHeaders.contentLengthHeader,
    HttpHeaders.contentRangeHeader,
    HttpHeaders.acceptRangesHeader,
    HttpHeaders.lastModifiedHeader,
    HttpHeaders.etagHeader,
    HttpHeaders.contentEncodingHeader,
  ];

  static List<int> _decodeKey(String hex) {
    if (hex.length != 32) {
      throw const Mp4StructureError('视频解密密钥无效');
    }
    return <int>[
      for (int i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
  }
}
