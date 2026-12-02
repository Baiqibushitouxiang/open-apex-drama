import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/services/runtime_config.dart';

void main() {
  const String channelKey = 'runtime.playbackChannel.v1';
  const String fetchedAtKey = 'runtime.playbackChannel.fetchedAt.v1';
  final DateTime base = DateTime(2026, 12, 2, 10);

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    RuntimeConfig.resetForTest();
  });

  test('通道名解析，未知取值回落到 auto', () {
    expect(PlaybackChannel.parse('v5'), PlaybackChannel.v5);
    expect(PlaybackChannel.parse('video_tab'), PlaybackChannel.videoTab);
    expect(PlaybackChannel.parse(' VideoTab '), PlaybackChannel.videoTab);
    expect(PlaybackChannel.parse('tab'), PlaybackChannel.videoTab);
    expect(PlaybackChannel.parse('legacy'), PlaybackChannel.legacy);
    expect(PlaybackChannel.parse('video_model'), PlaybackChannel.legacy);
    expect(PlaybackChannel.parse('v7'), PlaybackChannel.auto);
    expect(PlaybackChannel.parse(null), PlaybackChannel.auto);
    expect(PlaybackChannel.auto.wire, '');
    expect(PlaybackChannel.v5.wire, 'v5');
    expect(PlaybackChannel.videoTab.wire, 'video_tab');
    expect(PlaybackChannel.legacy.wire, 'legacy');
  });

  test('第一个镜像失败时换下一个，成功后写缓存', () async {
    final List<String> requested = <String>[];
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async {
        requested.add(uri.toString());
        if (requested.length == 1) {
          return null;
        }
        return '{"playback":{"channel":"video_tab"}}';
      },
    );

    expect(requested, hasLength(2));
    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.videoTab);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(channelKey), 'video_tab');
    expect(prefs.getInt(fetchedAtKey), base.millisecondsSinceEpoch);
  });

  test('缓存未过期时不再请求', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      channelKey: 'v5',
      fetchedAtKey: base.millisecondsSinceEpoch,
    });
    int calls = 0;
    await RuntimeConfig.load(
      now: () => base.add(const Duration(hours: 1)),
      fetch: (Uri uri) async {
        calls++;
        return '{"playback":{"channel":"v5"}}';
      },
    );

    expect(calls, 0);
    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.v5);
  });

  test('缓存过期且所有镜像失败时沿用旧值', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      channelKey: 'video_tab',
      fetchedAtKey: base.millisecondsSinceEpoch,
    });
    await RuntimeConfig.load(
      now: () => base.add(const Duration(hours: 7)),
      fetch: (Uri uri) async => throw const FormatException('offline'),
    );

    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.videoTab);
  });

  test('签名服务地址与 token 一起读入并缓存', () async {
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async =>
          '{"signer":{"url":"http://127.0.0.1:19830","token":"t1"}}',
    );

    expect(RuntimeConfig.signerUrl.value, 'http://127.0.0.1:19830');
    expect(RuntimeConfig.signerToken.value, 't1');
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('runtime.signerUrl.v1'), 'http://127.0.0.1:19830');
    expect(prefs.getString('runtime.signerToken.v1'), 't1');
  });

  test('缓存里的签名服务地址在启动时生效', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v1': 'http://10.0.0.2:19830',
      'runtime.signerToken.v1': '',
      fetchedAtKey: base.millisecondsSinceEpoch,
    });
    await RuntimeConfig.load(now: () => base, fetch: (_) async => null);

    expect(RuntimeConfig.signerUrl.value, 'http://10.0.0.2:19830');
  });

  test('配置结构不对时保持默认回退链', () async {
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async => '{"playback":{}}',
    );

    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.auto);
  });
}
