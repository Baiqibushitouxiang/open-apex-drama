import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/data/mappers.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/sdk_repositories.dart';
import 'package:apexduanju/models/playback.dart';

/// 只实现仓库会调到的播放解析，其余接口一律视为未被调用。
class _StubClient implements OpenhongguoClient {
  _StubClient(this._steps);

  /// 每次解析返回什么；用尽后重复最后一个。
  final List<Future<PlaybackResult> Function()> _steps;
  int resolveCalls = 0;
  bool released = false;

  @override
  Future<PlaybackResult> resolvePlayback(String episodeId, {String channel = ''}) {
    final int index = resolveCalls.clamp(0, _steps.length - 1);
    resolveCalls++;
    return _steps[index]();
  }

  @override
  Future<void> release() async {
    released = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _StubService implements OpenhongguoService {
  _StubService(this.stub);

  final _StubClient stub;

  @override
  Future<OpenhongguoClient> client() async => stub;

  @override
  Future<void> resetDevice() async {}

  @override
  Future<void> release() async {}
}

/// 可解码的一档 720p 流（以「步骤」形式给出，便于脚本化多次解析）。
Future<PlaybackResult> Function() _playable(String url) =>
    () async => PlaybackResult(
      playback: Playback(
        episodeId: '',
        streams: <VideoStream>[
          VideoStream(definition: '720p', url: url, height: 720),
        ],
      ),
    );

/// 全部档位都是 bytevc2：地址有效但解不了码。
Future<PlaybackResult> _bytevc2() async => PlaybackResult(
  playback: Playback(
    episodeId: '',
    streams: <VideoStream>[
      VideoStream(
        definition: '720p',
        url: 'https://cdn.example/bad.m3u8',
        height: 720,
        codec: 'bytevc2',
      ),
    ],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// 注入一个真实的轮换器，但把建档与注册全部换成替身。
  ({DeviceRotation rotation, List<_StubClient> created}) rotation({
    required List<Future<PlaybackResult> Function()> steps,
    bool verifyPasses = true,
    Directory? root,
    DateTime Function()? now,
  }) {
    final List<_StubClient> created = <_StubClient>[];
    final DeviceRotation rotation = DeviceRotation(
      currentClient: () async =>
          _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]),
      adopt: (OpenhongguoClient client) {},
      now: now ?? DateTime.now,
      rootDirectory: () async =>
          root ?? Directory.systemTemp.createTempSync('apex-rotation-test-'),
      create: (ClientOptions options) async {
        final _StubClient client = _StubClient(
          verifyPasses ? steps : <Future<PlaybackResult> Function()>[_bytevc2],
        );
        created.add(client);
        return client;
      },
      remember: (String name) async {},
    );
    return (rotation: rotation, created: created);
  }

  SdkPlaybackRepository repo(_StubClient client, {DeviceRotation? rotation}) {
    return SdkPlaybackRepository(
      service: _StubService(client),
      resolveBackoff: const <Duration>[],
      rotation: rotation,
    );
  }

  group('坏流不入缓存', () {
    test('全部不可解码的结果每次解析都重新请求服务端', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_bytevc2],
      );
      final SdkPlaybackRepository r = repo(client);

      await r.resolve('ep1');
      await r.resolve('ep1');

      expect(client.resolveCalls, 2);
    });

    test('可解码的结果仍然只请求一次', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_playable('https://cdn.example/a')],
      );
      final SdkPlaybackRepository r = repo(client);

      await r.resolve('ep1');
      await r.resolve('ep1');

      expect(client.resolveCalls, 1);
    });

    test('缓存条目超过上限时淘汰最早写入的那条', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_playable('https://cdn.example/a')],
      );
      final SdkPlaybackRepository r = repo(client);
      for (int i = 0; i < 129; i++) {
        await r.resolve('ep$i');
      }
      expect(client.resolveCalls, 129);

      // 第 0 集已被淘汰，需要重新请求；刚写入的还在缓存里。
      await r.resolve('ep0');
      expect(client.resolveCalls, 130);
      await r.resolve('ep128');
      expect(client.resolveCalls, 130);
    });
  });

  group('resolveForPlayback 取址恢复', () {
    test('第一次就拿到可解码流时不额外请求', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_playable('https://cdn.example/a')],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(steps: <Future<PlaybackResult> Function()>[]);
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final PlaybackBundle bundle = await r.resolveForPlayback('ep1');

      expect(bundle.hasPlayableStream, isTrue);
      expect(client.resolveCalls, 1);
      expect(rot.created, isEmpty);
    });

    test('全坏流时原地重解析一次，第二次拿到可解码流就用它', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[
          _bytevc2,
          _playable('https://cdn.example/ok'),
        ],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(steps: <Future<PlaybackResult> Function()>[]);
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final PlaybackBundle bundle = await r.resolveForPlayback('ep1');

      expect(client.resolveCalls, 2);
      expect(bundle.hasPlayableStream, isTrue);
      expect(bundle.streams.first.url, 'https://cdn.example/ok');
      // 换设备的兜底没有被动用。
      expect(rot.created, isEmpty);
    });

    test('重解析仍是坏流时换一台新设备，成功后写入缓存', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_bytevc2],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(
            steps: <Future<PlaybackResult> Function()>[
              _playable('https://cdn.example/fresh'),
            ],
          );
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final PlaybackBundle bundle = await r.resolveForPlayback('ep1');

      expect(client.resolveCalls, 2);
      expect(rot.created, hasLength(2)); // 验证一台 + 接管时按常规配置重建一台
      expect(bundle.streams.first.url, 'https://cdn.example/fresh');

      // 恢复出来的结果已入缓存：再点播不再请求。
      final PlaybackBundle again = await r.resolve('ep1');
      expect(again, same(bundle));
      expect(client.resolveCalls, 2);
    });

    test('换设备也没拿到可解码流时交出最后一次结果，不抛错', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_bytevc2],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(
            steps: <Future<PlaybackResult> Function()>[_bytevc2],
            verifyPasses: false,
          );
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final PlaybackBundle bundle = await r.resolveForPlayback('ep1');

      expect(bundle.allUndecodable, isTrue);
      // 坏流仍然不进缓存，下次点播还有机会恢复。
      await r.resolveForPlayback('ep1');
      expect(client.resolveCalls, 4);
    });

    test('并发点播同一集只走一轮恢复', () async {
      final Completer<void> gate = Completer<void>();
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[
          () async {
            await gate.future;
            return _bytevc2();
          },
          _playable('https://cdn.example/ok'),
        ],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(steps: <Future<PlaybackResult> Function()>[]);
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final Future<PlaybackBundle> first = r.resolveForPlayback('ep1');
      final Future<PlaybackBundle> second = r.resolveForPlayback('ep1');
      gate.complete();
      final List<PlaybackBundle> results = await Future.wait(
        <Future<PlaybackBundle>>[first, second],
      );

      expect(client.resolveCalls, 2);
      expect(results.first.streams.first.url, results.last.streams.first.url);
    });
  });

  group('DeviceRotation', () {
    test('有收益才接管；验证没通过时不接管也不留临时档案', () async {
      final Directory root = Directory.systemTemp.createTempSync('apex-rot-');
      addTearDown(() async {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
      });
      OpenhongguoClient? adopted;
      final DeviceRotation rot = DeviceRotation(
        currentClient: () async =>
            _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]),
        adopt: (OpenhongguoClient client) => adopted = client,
        rootDirectory: () async => root,
        create: (ClientOptions options) async =>
            _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]),
        remember: (String name) async {},
      );

      final PlaybackBundle? result = await rot.rotate<PlaybackBundle>((
        OpenhongguoClient client,
      ) async {
        final PlaybackBundle bundle = bundleFrom(
          await client.resolvePlayback('ep1'),
        );
        return bundle.hasPlayableStream ? bundle : null;
      });

      expect(result, isNull);
      expect(adopted, isNull);
      expect(await root.list().toList(), isEmpty);
    });

    test('冷却期内不再发起第二轮轮换', () async {
      DateTime now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final Directory root = Directory.systemTemp.createTempSync('apex-rot-');
      addTearDown(() async {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
      });
      int created = 0;
      final DeviceRotation rot = DeviceRotation(
        currentClient: () async =>
            _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]),
        adopt: (OpenhongguoClient client) {},
        now: () => now,
        rootDirectory: () async => root,
        create: (ClientOptions options) async {
          created++;
          return _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]);
        },
        remember: (String name) async {},
      );

      Future<PlaybackBundle?> attempt() =>
          rot.rotate<PlaybackBundle>((OpenhongguoClient client) async {
            return bundleFrom(await client.resolvePlayback('ep1'));
          });

      // 一轮成功轮换会注册两台：验证一台，接管时按常规配置重建一台。
      await attempt();
      expect(created, 2);
      await attempt();
      expect(created, 2, reason: '冷却期内不应再注册新设备');

      now = now.add(DeviceRotation.cooldown + const Duration(seconds: 1));
      await attempt();
      expect(created, 4);
    });
  });
}
