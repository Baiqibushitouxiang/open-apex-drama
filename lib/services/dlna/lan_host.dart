import 'dart:io';
import 'dart:typed_data';

/// 电视可达的本机局域网 IPv4。
///
/// 优先按「往电视方向发一个 UDP 包」问路由表本机出口地址——多网卡
/// （VPN、虚拟网卡、有线 + 无线）时按网卡名猜会选错网段。问不到时退回
/// 扫描私有地址的网卡。
Future<String?> resolveLanHost(String? towardHost) async {
  final InternetAddress? target = towardHost == null
      ? null
      : InternetAddress.tryParse(towardHost);
  if (target != null) {
    final String? probed = await _probeLocalAddress(target);
    if (probed != null) {
      return probed;
    }
  }
  return _scanInterfaces();
}

Future<String?> _probeLocalAddress(InternetAddress target) async {
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    // 空包发往丢弃端口（9）；目的地址不可达也没关系，路由查询在发包时就完成。
    socket.send(Uint8List(0), target, 9);
    final InternetAddress local = socket.address;
    final bool usable =
        local.address != '0.0.0.0' &&
        !local.isLoopback &&
        !local.address.startsWith('169.254.');
    return usable ? local.address : null;
  } catch (_) {
    return null;
  } finally {
    socket?.close();
  }
}

Future<String?> _scanInterfaces() async {
  final List<NetworkInterface> interfaces;
  try {
    interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
  } catch (_) {
    return null;
  }
  String? fallback;
  for (final NetworkInterface interface in interfaces) {
    final bool wireless = _wirelessNames.any(
      (String name) => interface.name.toLowerCase().contains(name),
    );
    for (final InternetAddress address in interface.addresses) {
      if (!_isPrivateIPv4(address.address)) {
        continue;
      }
      if (wireless) {
        return address.address;
      }
      fallback ??= address.address;
    }
  }
  return fallback;
}

const List<String> _wirelessNames = <String>['wlan', 'wifi', 'wi-fi', 'en0'];

/// 只接受 RFC1918 私有地址；公网地址电视也访问不到。
bool _isPrivateIPv4(String address) {
  final List<int> parts = address
      .split('.')
      .map((String part) => int.tryParse(part) ?? -1)
      .toList();
  if (parts.length != 4 || parts.any((int part) => part < 0 || part > 255)) {
    return false;
  }
  if (parts[0] == 10) {
    return true;
  }
  if (parts[0] == 192 && parts[1] == 168) {
    return true;
  }
  return parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31;
}
