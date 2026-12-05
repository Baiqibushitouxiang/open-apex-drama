import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'dlna_description.dart';
import 'dlna_device.dart';
import 'lan_http.dart';

const List<String> _searchTargets = <String>[
  'urn:schemas-upnp-org:device:MediaRenderer:1',
  'urn:schemas-upnp-org:service:AVTransport:1',
  'upnp:rootdevice',
  'ssdp:all',
];

/// 通过 SSDP 搜索同一局域网内的 DLNA 媒体渲染设备。
///
/// 只做 M-SEARCH（不做开机广播订阅）：搜索结果用于用户手动选择设备。
/// 响应是发回本机临时端口的单播包，收包不依赖组播权限；但多网卡机器
/// （VPN、虚拟网卡、有线 + 无线）的默认出口未必是电视所在的网段，所以
/// 每个网卡各开一个 socket 发送。
class DlnaDiscovery {
  const DlnaDiscovery();

  /// 搜索并返回可用设备（只保留声明了 AVTransport 的）。
  Future<List<DlnaDevice>> scan({
    Duration timeout = const Duration(seconds: 3),
    int attempts = 3,
  }) async {
    final Set<String> locations = await _search(timeout, attempts);
    final List<DlnaDevice?> described = await Future.wait(
      locations.map((String location) => fetchDeviceDescription(Uri.parse(location))),
    );
    final List<DlnaDevice> devices = described.whereType<DlnaDevice>().toList();
    devices.sort(
      (DlnaDevice a, DlnaDevice b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return devices;
  }

  Future<Set<String>> _search(Duration timeout, int attempts) async {
    final List<InternetAddress> binds = await _bindAddresses();
    final List<RawDatagramSocket> sockets = <RawDatagramSocket>[];
    for (final InternetAddress address in binds) {
      try {
        final RawDatagramSocket socket = await RawDatagramSocket.bind(address, 0);
        socket.broadcastEnabled = true;
        sockets.add(socket);
      } catch (_) {
        // 某个网卡绑不上（已断开 / 无权限）不影响其他网卡。
      }
    }
    if (sockets.isEmpty) {
      throw StateError('无法启动局域网搜索，请检查网络权限');
    }
    final Set<String> locations = <String>{};
    final InternetAddress group = InternetAddress('239.255.255.250');
    for (final RawDatagramSocket socket in sockets) {
      socket.listen((RawSocketEvent event) {
        if (event != RawSocketEvent.read) {
          return;
        }
        final Datagram? datagram = socket.receive();
        if (datagram == null) {
          return;
        }
        final String? location = _header(
          utf8.decode(datagram.data, allowMalformed: true),
        );
        if (location != null) {
          locations.add(location);
        }
      });
    }
    int sent = 0;
    void send() {
      if (sent >= attempts) {
        return;
      }
      sent++;
      for (final RawDatagramSocket socket in sockets) {
        for (final String target in _searchTargets) {
          try {
            socket.send(utf8.encode(_searchRequest(target)), group, 1900);
          } catch (_) {
            // 单次发送失败（例如网络切换）不终止整个搜索。
          }
        }
      }
    }

    send();
    final Timer repeat = Timer.periodic(const Duration(milliseconds: 600), (_) => send());
    try {
      await Future<void>.delayed(timeout);
    } finally {
      repeat.cancel();
      for (final RawDatagramSocket socket in sockets) {
        socket.close();
      }
    }
    return locations;
  }

  Future<List<InternetAddress>> _bindAddresses() async {
    final List<InternetAddress> addresses = <InternetAddress>[];
    try {
      for (final NetworkInterface interface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      )) {
        addresses.addAll(interface.addresses);
      }
    } catch (_) {
      // 列不出网卡时退回默认出口。
    }
    return addresses.isEmpty ? <InternetAddress>[InternetAddress.anyIPv4] : addresses;
  }

  static String _searchRequest(String target) => 'M-SEARCH * HTTP/1.1\r\n'
      'HOST: 239.255.255.250:1900\r\n'
      'MAN: "ssdp:discover"\r\n'
      'MX: 2\r\n'
      'ST: $target\r\n'
      'USER-AGENT: ApexDrama/1.0 UPnP/1.1\r\n'
      '\r\n';

  /// 解析 SSDP 响应里的 LOCATION（大小写不敏感）；不是 http 地址的忽略。
  static String? _header(String text) {
    for (final String line in const LineSplitter().convert(text)) {
      final int colon = line.indexOf(':');
      if (colon < 0 || line.substring(0, colon).trim().toUpperCase() != 'LOCATION') {
        continue;
      }
      final String value = line.substring(colon + 1).trim();
      final Uri? uri = Uri.tryParse(value);
      if (uri != null && uri.scheme == 'http' && uri.host.isNotEmpty) {
        return value;
      }
    }
    return null;
  }
}

/// 拉取设备描述文档并解析；拿不到或不支持视频投屏时返回 null。
Future<DlnaDevice?> fetchDeviceDescription(
  Uri location, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 4),
}) async {
  final http.Client sender = client ?? lanHttpClient();
  try {
    final http.Response response = await sender
        .get(
          location,
          headers: <String, String>{'User-Agent': 'ApexDrama/1.0 UPnP/1.1'},
        )
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return null;
    }
    return parseDeviceDescription(utf8.decode(response.bodyBytes, allowMalformed: true), location);
  } catch (_) {
    return null;
  } finally {
    if (client == null) {
      sender.close();
    }
  }
}
