import 'package:apexduanju/services/dlna/cast_controller.dart';
import 'package:apexduanju/services/dlna/cast_media.dart';
import 'package:apexduanju/services/dlna/cast_proxy.dart';
import 'dart:async';

import 'package:apexduanju/services/dlna/cast_queue.dart';
import 'package:apexduanju/services/dlna/dlna_control.dart';
import 'package:apexduanju/services/dlna/dlna_description.dart';
import 'package:apexduanju/services/dlna/dlna_device.dart';
import 'package:apexduanju/services/dlna/dlna_manual.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTransport implements CastTransport {
  final List<String> calls = <String>[];
  String state = 'PLAYING';

  /// 不为 null 时 play() 会挂到它完成，用来模拟「连接途中」。
  Completer<void>? gate;

  /// 不为 null 时 transportState() 会挂到它完成，模拟「设备回话很慢」。
  Completer<void>? stateGate;

  /// 分别让 stop() / pause() 挂到各自完成；暂停挂起结束后抛错。
  Completer<void>? stopGate;
  Completer<void>? pauseGate;

  /// 下一次 play() 抛错，用来模拟启动失败。
  bool failNextPlay = false;
  Duration current = Duration.zero;
  int stateChecks = 0;

  @override
  Future<void> setAvTransportUri({required String uri, required String title, String mime = 'video/mp4'}) async {
    calls.add('setUri:$title');
  }

  @override
  Future<void> play() async {
    calls.add('play');
    if (failNextPlay) {
      failNextPlay = false;
      throw const DlnaException('设备拒绝播放');
    }
    await gate?.future;
  }

  @override
  Future<void> pause() async {
    state = 'PAUSED_PLAYBACK';
    calls.add('pause');
    if (pauseGate != null) {
      await pauseGate!.future;
      pauseGate = null;
      throw const DlnaException('暂停指令超时');
    }
  }

  @override
  Future<void> stop() async {
    state = 'STOPPED';
    calls.add('stop');
    await stopGate?.future;
  }

  @override
  Future<void> seek(Duration position) async {
    current = position;
    calls.add('seek:${position.inSeconds}');
  }

  @override
  Future<String> transportState() async {
    stateChecks++;
    await stateGate?.future;
    return state;
  }

  @override
  Future<Duration?> position() async => current;

  @override
  void close() => calls.add('close');
}

class _StubProxy extends CastProxyServer {
  @override
  Future<String> start({
    required CastMedia media,
    required String userAgent,
    String? towardHost,
  }) async => 'http://127.0.0.1:9999/cast/t.${media.extension}';

  @override
  Future<void> stop() async {}
}

void main() {
  final DlnaDevice device = DlnaDevice(
    name: '客厅电视',
    location: Uri.parse('http://192.168.1.9:8080/desc.xml'),
    avTransportUrl: Uri.parse('http://192.168.1.9:8080/av'),
  );

  group('CastController', () {
    test('先 Play 等设备报 PLAYING 再 Seek，播完自动连播下一集并上报进度', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<CastProgress> reported = <CastProgress>[];
      final List<int> loaded = <int>[];
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);

      await controller.start(
        device: device,
        queue: CastQueue(
          episodeCount: 2,
          load: (int ep, {bool fresh = false}) async {
            loaded.add(ep);
            return CastMedia(
              upstream: Uri.parse('http://example.invalid/$ep.mp4'),
              duration: const Duration(seconds: 60),
            );
          },
          title: (int ep) => '测试剧 第$ep集',
          onProgress: reported.add,
        ),
        episode: 1,
        userAgent: 'UA',
        startAt: const Duration(seconds: 25),
      );

      expect(controller.phase, CastPhase.casting);
      expect(
        transport.calls.take(3),
        orderedEquals(<String>['setUri:测试剧 第1集', 'play', 'seek:25']),
      );

      // 模拟播放到片尾然后电视停住 → 应自动切第 2 集。
      await Future<void>.delayed(const Duration(milliseconds: 40));
      transport
        ..current = const Duration(seconds: 58)
        ..state = 'STOPPED';
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(loaded, <int>[1, 2]);
      expect(controller.episode, 2);
      expect(reported.any((CastProgress p) => p.episode == 1 && p.completed), isTrue);

      final stopped = await controller.stop();
      expect(stopped.episode, 2);
      expect(controller.phase, CastPhase.idle);
    });
  });

  group('CastController 停止与重试', () {
    test('连接途中结束投屏：给设备发 Stop，之后不再补发播放 / 跳转', () async {
      final _FakeTransport transport = _FakeTransport();
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
      );
      transport.gate = Completer<void>();
      final Future<void> starting = controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        startAt: const Duration(seconds: 30),
        queue: CastQueue(
          episodeCount: 1,
          load: (int _, {bool fresh = false}) async => CastMedia(
            upstream: Uri.parse('http://example.invalid/1.mp4'),
          ),
          title: (int _) => '第1集',
          onProgress: (_) {},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(transport.calls, contains('play'));
      await controller.stop();
      expect(transport.calls, contains('stop'));
      // 被挂起的 play() 这才返回：不能再去 Seek 或进入播放态。
      transport.gate!.complete();
      await starting;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(transport.calls.where((String c) => c.startsWith('seek')), isEmpty);
      expect(controller.phase, CastPhase.idle);
    });

    test('失败后重试会强制重新解析；出错时销毁仍会给设备发 Stop', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<bool> freshFlags = <bool>[];
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
      );
      transport.failNextPlay = true;
      await controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        queue: CastQueue(
          episodeCount: 1,
          load: (int _, {bool fresh = false}) async {
            freshFlags.add(fresh);
            return CastMedia(upstream: Uri.parse('http://example.invalid/1.mp4'));
          },
          title: (int _) => '第1集',
          onProgress: (_) {},
        ),
      );
      expect(controller.phase, CastPhase.error);
      expect(freshFlags, <bool>[false]);

      await controller.retry();
      expect(freshFlags, <bool>[false, true]);
      controller.dispose();
      expect(transport.calls.last, isNot('close'));
      expect(transport.calls, contains('stop'));
    });
  });

  group('CastController 停止与晚到的轮询', () {
    test('查询设备的请求晚回来：结束后不能被它触发连播', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<int> loaded = <int>[];
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        duration: const Duration(seconds: 60),
        queue: CastQueue(
          episodeCount: 3,
          load: (int ep, {bool fresh = false}) async {
            loaded.add(ep);
            return CastMedia(upstream: Uri.parse('http://example.invalid/$ep.mp4'));
          },
          title: (int ep) => '第$ep集',
          onProgress: (_) {},
        ),
      );
      // 已经正常播过（_played 为真），下一轮查询挂在设备回话上。
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(transport.calls.where((String c) => c == 'play').length, 1);
      transport.stateGate = Completer<void>();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      transport
        ..state = 'STOPPED'
        ..current = const Duration(seconds: 59);
      final Future<void> stopping = controller.stop();
      // stop 自己会读位置 / 发 Stop（不走被挂起的那个查询）。
      await stopping;
      // 被挂起的轮询这时才回来，带着「播完了」：必须整个作废。
      transport.stateGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(loaded, <int>[1]);
      expect(controller.phase, CastPhase.idle);
      expect(transport.calls.where((String c) => c.contains('SetUri') || c == 'play').length,
          lessThanOrEqualTo(2));
    });
  });

  group('CastController 停止窗口与晚到的控制指令', () {
    Future<CastController> casting(
      _FakeTransport transport,
      List<int> loaded,
    ) async {
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        duration: const Duration(seconds: 60),
        queue: CastQueue(
          episodeCount: 3,
          load: (int ep, {bool fresh = false}) async {
            loaded.add(ep);
            return CastMedia(upstream: Uri.parse('http://example.invalid/$ep.mp4'));
          },
          title: (int ep) => '第$ep集',
          onProgress: (_) {},
        ),
      );
      return controller;
    }

    test('停止还在等设备回话时点下一集无效；重复停止复用同一次', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<int> loaded = <int>[];
      final CastController controller = await casting(transport, loaded);
      transport.stopGate = Completer<void>();
      final Future<({int episode, Duration position})> first = controller.stop();
      final Future<({int episode, Duration position})> second = controller.stop();
      expect(identical(first, second), isTrue);
      await controller.next();
      await controller.reload();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(loaded, <int>[1], reason: '停止期间不能起新的一集');
      expect(transport.calls.where((String c) => c == 'stop').length, 1);
      transport.stopGate!.complete();
      await first;
      expect(controller.phase, CastPhase.idle);
      expect(controller.canNext, isFalse);
    });

    test('上一集挂起的暂停请求晚到失败，不能把新一集打成出错', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<int> loaded = <int>[];
      final CastController controller = await casting(transport, loaded);
      transport.pauseGate = Completer<void>();
      final Future<void> pausing = controller.pause();
      await controller.next();
      expect(controller.episode, 2);
      transport.pauseGate!.complete();
      await pausing;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(controller.phase, CastPhase.casting);
      expect(controller.errorMessage, isEmpty);
    });

    test('回源断流让设备中途停住：转出错态，重试从原位置重新取址', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<int> loaded = <int>[];
      final List<bool> freshFlags = <bool>[];
      final _StubProxy proxy = _StubProxy();
      final CastController controller = CastController(
        proxy: proxy,
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        duration: const Duration(seconds: 60),
        queue: CastQueue(
          episodeCount: 3,
          load: (int ep, {bool fresh = false}) async {
            loaded.add(ep);
            freshFlags.add(fresh);
            return CastMedia(upstream: Uri.parse('http://example.invalid/$ep.mp4'));
          },
          title: (int ep) => '第$ep集',
          onProgress: (_) {},
        ),
      );
      proxy.lastError = '视频地址已过期，请结束投屏后重新开始';
      await Future<void>.delayed(const Duration(milliseconds: 80));
      transport
        ..state = 'STOPPED'
        ..current = const Duration(seconds: 30);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.phase, CastPhase.error, reason: '没播完就停 + 回源报错 = 断流');
      expect(controller.errorMessage, contains('已过期'));
      expect(controller.position, const Duration(seconds: 30));

      await controller.retry();
      expect(freshFlags.last, isTrue);
      expect(controller.phase, CastPhase.casting);
      expect(transport.calls.last, isNot('stop'));
    });
  });

  group('CastController 播完判定', () {
    test('设备一直报播放中但进度越过时长，也算播完并连播', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<CastProgress> reported = <CastProgress>[];
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.start(
        device: device,
        queue: CastQueue(
          episodeCount: 2,
          load: (int ep, {bool fresh = false}) async => CastMedia(
            upstream: Uri.parse('http://example.invalid/$ep.mp4'),
            duration: const Duration(seconds: 60),
          ),
          title: (int ep) => '第$ep集',
          onProgress: reported.add,
        ),
        episode: 1,
        userAgent: 'UA',
      );
      transport.current = const Duration(seconds: 58);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(controller.episode, 1, reason: '差 2 秒到片尾不应提前判完');

      transport.current = const Duration(seconds: 62);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.episode, 2);
      expect(reported.any((CastProgress p) => p.episode == 1 && p.completed), isTrue);
    });
  });

  group('描述解析与手动探测', () {
    test('带命名空间的描述文档解析出 AVTransport 与友好名', () {
      const String xml = '''
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <friendlyName>卧室电视</friendlyName>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
        <controlURL>/upnp/control/av</controlURL>
      </service>
    </serviceList>
  </device>
</root>''';
      final DlnaDevice? parsed = parseDeviceDescription(
        xml,
        Uri.parse('http://192.168.1.9:8080/desc.xml'),
      );
      expect(parsed?.name, '卧室电视');
      expect(parsed?.avTransportUrl, Uri.parse('http://192.168.1.9:8080/upnp/control/av'));
    });

    test('只填 IP 时按常见路径探测，返回第一个支持的设备', () async {
      final List<Uri> tried = <Uri>[];
      final ManualDeviceProbe probe = ManualDeviceProbe(
        fetch: (Uri location) async {
          tried.add(location);
          return location.path == '/dd.xml' ? device : null;
        },
      );
      final DlnaDevice? found = await probe.probe('192.168.1.9:8080');
      expect(found?.name, '客厅电视');
      expect(found?.manual, isTrue);
      expect(tried.length, greaterThan(1));
    });
  });
}
