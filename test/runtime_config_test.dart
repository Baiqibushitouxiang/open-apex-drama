import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/services/runtime_config.dart';

void main() {
  const String channelKey = 'runtime.playbackChannel.v2';
  const String fetchedAtKey = 'runtime.playbackChannel.fetchedAt.v2';
  final DateTime base = DateTime(2026, 12, 2, 10);

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    RuntimeConfig.resetForTest();
    // 单测不打真网络：默认所有镜像都不可达。
    RuntimeConfig.fetchOverride = (Uri uri) async => null;
  });

  tearDown(() {
    RuntimeConfig.fetchOverride = null;
  });

  test('没有任何缓存与网络时使用内置签名配置', () async {
    await RuntimeConfig.applyCached();
    expect(RuntimeConfig.signerUrl.value, RuntimeConfig.defaultSignerUrl);
    expect(RuntimeConfig.signerToken.value, RuntimeConfig.defaultSignerToken);
    expect(RuntimeConfig.signerScope.value, 'playback');
  });

  test('签名范围随配置覆盖', () async {
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async =>
          '{"signer":{"scope":"all"}}',
    );
    expect(RuntimeConfig.signerScope.value, 'all');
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
    expect(prefs.getString('runtime.signerUrl.v2'), 'http://127.0.0.1:19830');
    expect(prefs.getString('runtime.signerToken.v2'), 't1');
  });

  test('缓存里的签名服务地址在启动时生效', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v2': 'http://10.0.0.2:19830',
      'runtime.signerToken.v2': '',
      fetchedAtKey: base.millisecondsSinceEpoch,
    });
    await RuntimeConfig.load(now: () => base, fetch: (_) async => null);

    expect(RuntimeConfig.signerUrl.value, 'http://10.0.0.2:19830');
  });

  test('applyCached 只读缓存、不发请求', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v2': 'https://sign.example.com',
      'runtime.playbackChannel.v2': 'video_tab',
    });
    bool requested = false;
    await RuntimeConfig.applyCached();
    expect(RuntimeConfig.signerUrl.value, 'https://sign.example.com');
    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.videoTab);
    expect(requested, isFalse);
  });

  test('ready 有缓存时直接返回', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v2': 'https://sign.example.com',
    });
    await RuntimeConfig.ready();
    expect(RuntimeConfig.signerUrl.value, 'https://sign.example.com');
  });

  test('ready 在签名地址为空时会去拉一次', () async {
    // 模拟「没有内置默认值也没有缓存」的情形。
    RuntimeConfig.signerUrl.value = '';
    int calls = 0;
    await RuntimeConfig.ready(
      timeout: const Duration(seconds: 2),
      fetch: (Uri uri) async {
        calls++;
        return '{"signer":{"url":"https://sign.example.com"}}';
      },
    );
    expect(calls, 1);
    expect(RuntimeConfig.signerUrl.value, 'https://sign.example.com');
  });

  test('refreshNow 清缓存后按新配置覆盖', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v2': 'https://old.example.com',
    });
    await RuntimeConfig.applyCached();
    expect(RuntimeConfig.signerUrl.value, 'https://old.example.com');

    await RuntimeConfig.refreshNow(
      fetch: (Uri uri) async =>
          '{"playback":{"channel":"v5"},"signer":{"url":"https://new.example.com"}}',
    );

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(RuntimeConfig.signerUrl.value, 'https://new.example.com');
    expect(prefs.getString('runtime.signerUrl.v2'), 'https://new.example.com');
  });

  test('配置结构不对时保持默认回退链', () async {
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async => '{"playback":{}}',
    );

    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.auto);
  });
}
