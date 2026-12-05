import 'dart:async';

import 'package:flutter/material.dart';

import '../services/dlna/dlna_device.dart';
import '../services/dlna/dlna_manual.dart';

/// 手动添加电视的对话框：填 IP（或完整描述文档地址）后探测。
class ManualDeviceDialog extends StatefulWidget {
  const ManualDeviceDialog({super.key, required this.probe});

  final ManualDeviceProbe probe;

  @override
  State<ManualDeviceDialog> createState() => ManualDeviceDialogState();
}

class ManualDeviceDialogState extends State<ManualDeviceDialog> {
  final TextEditingController _input = TextEditingController();
  bool _probing = false;
  String _error = '';

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String text = _input.text.trim();
    if (text.isEmpty || _probing) {
      return;
    }
    setState(() {
      _probing = true;
      _error = '';
    });
    final DlnaDevice? found = await widget.probe.probe(text);
    if (!mounted) {
      return;
    }
    if (found != null) {
      Navigator.of(context).pop(found);
      return;
    }
    setState(() {
      _probing = false;
      _error = '没有在这个地址找到支持投屏的设备。请确认 IP 和端口（或粘贴完整的描述文档地址）。';
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('手动添加电视'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: _input,
            enabled: !_probing,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: '例如 192.168.1.5 或完整描述 URL',
              isDense: true,
            ),
            onSubmitted: (_) => unawaited(_submit()),
          ),
          if (_error.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _error,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _probing ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _probing ? null : () => unawaited(_submit()),
          child: Text(_probing ? '连接中…' : '添加'),
        ),
      ],
    );
  }
}
