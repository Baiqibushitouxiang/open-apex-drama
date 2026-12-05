import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// 局域网直连的 HTTP 客户端：显式绕过系统 / 环境代理。
///
/// 电视描述文档与 SOAP 控制地址都是局域网 IP。机器上开着代理软件
/// （环境里有 `http_proxy`）时，默认客户端会把请求交给代理，代理够不到
/// 局域网，表现为 502 或超时——看起来像「电视连不上」，实际请求根本没出门。
http.Client lanHttpClient({Duration timeout = const Duration(seconds: 4)}) {
  String direct(Uri _) => 'DIRECT';
  final HttpClient raw = HttpClient()
    ..findProxy = direct
    ..connectionTimeout = timeout;
  return IOClient(raw);
}
