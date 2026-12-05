import 'dlna_device.dart';

/// 解析 UPnP 设备描述文档，取出展示名与 AVTransport / RenderingControl
/// 控制地址。
///
/// 不引入 XML 依赖：文档结构固定，只需要几个字段；按 `<service>` 分块提取，
/// 同时兼容带命名空间前缀（`<u:serviceType>`）。描述文档可能是 GBK 等非
/// UTF-8 编码（老电视常见），名称解不出来时退回主机名，不影响控制。
DlnaDevice? parseDeviceDescription(String xml, Uri location) {
  if (xml.trim().isEmpty) {
    return null;
  }
  final String name = _firstTag(xml, 'friendlyName');
  final List<_ServiceBlock> services = _serviceBlocks(xml);
  final String? avTransport = _controlUrl(services, 'AVTransport:1');
  if (avTransport == null) {
    return null;
  }
  final String? rendering = _controlUrl(services, 'RenderingControl:1');
  return DlnaDevice(
    name: _readable(name) ? _unescape(name) : location.host,
    location: location,
    avTransportUrl: location.resolve(avTransport),
    renderingControlUrl:
        rendering == null ? null : location.resolve(rendering),
    modelName: _unescape(_firstTag(xml, 'modelName')),
    manufacturer: _unescape(_firstTag(xml, 'manufacturer')),
  );
}

class _ServiceBlock {
  const _ServiceBlock(this.type, this.controlUrl);

  final String type;
  final String controlUrl;
}

List<_ServiceBlock> _serviceBlocks(String xml) {
  final RegExp block = RegExp(
    r'<(?:\w+:)?service\b[^>]*>(.*?)</(?:\w+:)?service>',
    caseSensitive: false,
    dotAll: true,
  );
  return <_ServiceBlock>[
    for (final RegExpMatch match in block.allMatches(xml))
      _ServiceBlock(
        _firstTag(match.group(1) ?? '', 'serviceType'),
        _firstTag(match.group(1) ?? '', 'controlURL'),
      ),
  ];
}

String? _controlUrl(List<_ServiceBlock> services, String suffix) {
  for (final _ServiceBlock service in services) {
    if (service.type.contains(suffix) && service.controlUrl.isNotEmpty) {
      return _unescape(service.controlUrl);
    }
  }
  return null;
}

/// 取第一个标签的文本内容（忽略命名空间前缀）。
String _firstTag(String xml, String tag) {
  final RegExp regExp = RegExp(
    '<(?:\\w+:)?$tag\\b[^>]*>(.*?)</(?:\\w+:)?$tag>',
    caseSensitive: false,
    dotAll: true,
  );
  return (regExp.firstMatch(xml)?.group(1) ?? '').trim();
}

String _unescape(String value) {
  if (!value.contains('&')) {
    return value;
  }
  return value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
}

/// 按容错方式解码后带替换符的名字不可读（多半不是 UTF-8），不展示。
bool _readable(String name) => name.isNotEmpty && !name.contains('\uFFFD');
