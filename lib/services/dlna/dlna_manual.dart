import 'dlna_device.dart';
import 'dlna_discovery.dart';

/// 手动添加电视：给无法组播搜索的平台（iOS 自签包没有组播授权）用。
///
/// 用户填电视 IP 或描述文档地址；只知道 IP 时，逐个尝试各品牌公开的
/// 描述文档路径，谁先给出带 AVTransport 的文档就用谁。
class ManualDeviceProbe {
  const ManualDeviceProbe({this.fetch});

  /// 仅用于测试注入；默认真实拉取描述文档。
  final Future<DlnaDevice?> Function(Uri location)? fetch;

  static const List<String> _paths = <String>[
    '/xml/description.xml',
    '/description.xml',
    '/dd.xml',
    '/device_description.xml',
    '/upnpdev/desc',
    '/dms/description.xml',
    '/desc/root.xml',
    '/upnpdesc.xml',
    '/dev/desc.xml',
    '/BasicDeviceDescription.xml',
  ];

  /// [input] 可以是 `192.168.1.5`、`192.168.1.5:8080` 或完整的描述文档 URL。
  Future<DlnaDevice?> probe(String input) async {
    final String text = input.trim();
    if (text.isEmpty) {
      return null;
    }
    if (text.contains('://')) {
      final Uri? uri = Uri.tryParse(text);
      return uri == null ? null : _fetch(uri);
    }
    final String host = text.replaceAll(RegExp(r'^https?://'), '');
    final String authority = host.contains(':') ? host : '$host:80';
    final List<Future<DlnaDevice?>> attempts = <Future<DlnaDevice?>>[
      for (final String path in _paths)
        _fetch(Uri.parse('http://$authority$path')),
    ];
    final List<DlnaDevice?> results = await Future.wait(attempts);
    for (final DlnaDevice? device in results) {
      if (device != null) {
        return device;
      }
    }
    return null;
  }

  Future<DlnaDevice?> _fetch(Uri location) async {
    final DlnaDevice? device = await (fetch ?? fetchDeviceDescription)(location);
    return device?.copyWith(manual: true);
  }
}
