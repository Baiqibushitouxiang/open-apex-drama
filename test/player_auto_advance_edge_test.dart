import 'dart:async';
import 'dart:typed_data';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// 自动连播的边界用例：补 [player_auto_advance_test] 没覆盖的几条分支。
///
/// - 拖到片尾后手动暂停：控制层要补弹，不能一直压着；
/// - 连播启动失败：过渡态必须收尾，错误页要能操作；
/// - 桌面截帧遮罩：截图成功时真的盖住、起播后真的撤掉；
/// - 桌面切集：复用预取结果，不重复消耗解析额度；
/// - 最后一集播完：回到普通暂停观感，不再开流。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  final _Harness harness = _Harness();

  tearDown(harness.reset);

  /// 假播放器报的时长是两分钟（见 [FakePlatformPlayer.episodeDuration]）。
  const Duration nearEnd = Duration(minutes: 1, seconds: 59, milliseconds: 500);

  testWidgets('拖到片尾后手动暂停，控制层在 350ms 后补弹', (
    WidgetTester tester,
  ) async {
    await harness.pump(tester);
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(harness.controlsOpacity(tester), 0, reason: '前置：控制层已自动收起');

    player.tickPosition(nearEnd);
    await tester.pump();
    await player.pause();
    await tester.pump();
    expect(
      harness.controlsOpacity(tester),
      0,
      reason: '片尾暂停先压住，等 completed 确认是不是连播',
    );

    await tester.pump(const Duration(milliseconds: 400));
    expect(
      harness.controlsOpacity(tester),
      greaterThan(0.5),
      reason: '不是连播就要把控制层放出来，否则用户没有入口',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('连播启动失败时恢复控制层并显示错误页', (WidgetTester tester) async {
    await harness.pump(tester, playback: _FailingNextEpisodeRepository());
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(harness.controlsOpacity(tester), 0);

    player.tickPosition(nearEnd);
    await tester.pump();
    player.emitEpisodeEnd();
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }

    expect(
      harness.controlsOpacity(tester),
      greaterThan(0.5),
      reason: '过渡失败后控制层必须回来，否则错误页没法重试',
    );
    expect(find.textContaining('失败'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('桌面端截图成功时用最后一帧遮罩，起播后撤掉', (
    WidgetTester tester,
  ) async {
    harness.screenshotBytes = _kTinyPng;
    await harness.pump(tester);
    final _ScreenshotFake player = harness.shotPlayer;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));

    await harness.captureLastFrame(tester, player, nearEnd);
    expect(player.shots, 1, reason: '片尾前应抓一帧');

    player.emitEpisodeEnd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(
      find.byType(RawImage),
      findsOneWidget,
      reason: '过渡期应盖着最后一帧，遮住 mpv 重新 open 的黑帧',
    );

    await harness.settle(tester);
    expect(find.byType(RawImage), findsNothing, reason: '新流就绪后应撤掉');
    expect(
      player.calls.where((String call) => call.startsWith('open:')),
      hasLength(2),
      reason: '应已自动连播到下一集',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('桌面端切集复用预取结果，第二集只解析一次', (
    WidgetTester tester,
  ) async {
    final _RecordingRepository repo = _RecordingRepository();
    await harness.pump(tester, playback: repo);
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await harness.settle(tester);
    expect(repo.resolveCount('${mockHero.id}-ep2'), 1, reason: '开播后应预解析下一集');

    await tester.drag(find.byType(PlayerScreen), const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 320));
    await harness.settle(tester);

    expect(
      repo.resolveCount('${mockHero.id}-ep2'),
      1,
      reason: '切集复用预取结果，不能再解析一次（匿名额度有限）',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('连播过渡超时后加载圈也恢复（给用户反馈）', (WidgetTester tester) async {
    await harness.pump(tester, playback: _HangingNextEpisodeRepository());
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(harness.controlsOpacity(tester), 0);

    player.tickPosition(nearEnd);
    await tester.pump();
    player.emitEpisodeEnd();
    await tester.pump();
    expect(harness.controlsOpacity(tester), 0, reason: '过渡刚开始应保持收起');

    await tester.pump(const Duration(seconds: 5));
    expect(harness.controlsOpacity(tester), 0, reason: '超时前仍然保持收起');

    // 兜底上限是 10 秒：解析挂住时不能一直「冻结帧 + 无控件 + 无加载圈」。
    // 控制层恢复由 player_auto_advance_test 覆盖，这里只钉住加载圈。
    await tester.pump(const Duration(seconds: 6));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('季末续播下一季，退出后保留实际看到的季、集和进度', (tester) async {
    final last = mockHero.episodeTitles.isEmpty ? 6 : mockHero.episodeTitles.length;
    final next = mockDramas.firstWhere((d) => d.id != mockHero.id);
    final detail = SeriesDetailData(drama: mockHero, isMultiSeason: true, seasons: [
      SeasonInfo(seriesId: next.id, title: next.title, index: 2, episodeCount: next.episodes),
      SeasonInfo(seriesId: mockHero.id, title: mockHero.title, index: 1, episodeCount: last),
    ]);
    await harness.pump(tester, episodeNumber: last, detail: detail);
    final player = harness.player;
    player.tickPosition(nearEnd);
    player.emitEpisodeEnd();
    await harness.settle(tester);
    expect(find.text(next.title), findsWidgets);
    expect((await WatchStore.load()).history().first.seriesId, next.id);
    player.emitEpisodeEnd();
    await harness.settle(tester);
    player.tickPosition(const Duration(seconds: 2));
    await tester.pump();
    player.tickPosition(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final history = (await WatchStore.load()).history();
    expect(history.first.seriesId, next.id);
    expect(history.first.lastEpisodeNumber, 2);
    expect(history.first.progressSeconds, 4);
    expect(history.firstWhere((entry) => entry.seriesId == mockHero.id).lastEpisodeNumber, last);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('最后一集播完回到普通暂停观感，不再开流', (WidgetTester tester) async {
    final int lastEpisode = mockHero.episodeTitles.isEmpty
        ? 6
        : mockHero.episodeTitles.length;
    await harness.pump(tester, episodeNumber: lastEpisode);
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(harness.controlsOpacity(tester), 0);

    player.tickPosition(nearEnd);
    await tester.pump();
    player.emitEpisodeEnd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(
      harness.controlsOpacity(tester),
      greaterThan(0.5),
      reason: '没有下一集时不该压住控制层',
    );
    expect(
      player.calls.where((String call) => call.startsWith('open:')),
      hasLength(1),
      reason: '最后一集不该再开流',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

/// 播放页测试夹具：注入假播放器、统一窗口尺寸与等待节奏。
class _Harness {
  final List<FakePlatformPlayer> _created = <FakePlatformPlayer>[];
  final FakeClock _clock = FakeClock();
  Uint8List? screenshotBytes;

  FakePlatformPlayer get player => _created.single;

  _ScreenshotFake get shotPlayer => _created.single as _ScreenshotFake;

  void reset() {
    _created.clear();
    screenshotBytes = null;
  }

  PlayerEnvironment _environment() => PlayerEnvironment(
    now: _clock.now,
    platformPlayerFactory: () {
      final FakePlatformPlayer created = screenshotBytes == null
          ? FakePlatformPlayer()
          : _ScreenshotFake(screenshotBytes!);
      _created.add(created);
      return created;
    },
  );

  /// mock 仓库带人为延迟，开流前还要等一帧再等 350ms：推进足够的时间。
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  /// 桌面尺寸：不走手机竖屏的上滑动画，链路最短。
  Future<void> pump(
    WidgetTester tester, {
    PlaybackRepository? playback,
    int episodeNumber = 1,
    SeriesDetailData? detail,
  }) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (detail != null)
            seriesDetailProvider(mockHero.id).overrideWith((ref) async => detail),
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            playback ?? MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(
            drama: mockHero,
            episodeNumber: episodeNumber,
            environment: _environment(),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// 控制层实际透明度：控制层隐藏时控件仍在树上，只是 opacity=0。
  double controlsOpacity(WidgetTester tester) {
    return tester
        .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
        .opacity;
  }

  /// 推进到 [position] 并等截图 + 图片解码完成。
  ///
  /// 图片编解码走真实事件循环，纯 fake async 推进不了，必须 `runAsync`。
  Future<void> captureLastFrame(
    WidgetTester tester,
    FakePlatformPlayer player,
    Duration position,
  ) async {
    await tester.runAsync(() async {
      player.tickPosition(position);
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    for (int i = 0; i < 12; i++) {
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
    }
  }
}

/// 支持截图的假播放器：返回一小张 PNG，用来验证遮罩链路。
class _ScreenshotFake extends FakePlatformPlayer {
  _ScreenshotFake(this.bytes);

  final Uint8List bytes;
  int shots = 0;

  @override
  Future<Uint8List?> screenshot({
    String? format = 'image/jpeg',
    bool includeLibassSubtitles = false,
  }) async {
    shots++;
    return bytes;
  }
}

/// 第二集解析失败：预取与连播启动都会失败，覆盖「过渡态收尾」分支。
class _FailingNextEpisodeRepository extends MockPlaybackRepository {
  @override
  Future<PlaybackBundle> resolve(String episodeId) async {
    if (episodeId.endsWith('-ep2')) {
      throw const ApiException(
        code: 'SERVER',
        message: 'boom',
        retryable: false,
      );
    }
    return super.resolve(episodeId);
  }
}


/// 第二集解析挂起（永不返回）：模拟服务端无响应。
class _HangingNextEpisodeRepository extends MockPlaybackRepository {
  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    if (episodeId.endsWith('-ep2')) {
      return Completer<PlaybackBundle>().future;
    }
    return super.resolve(episodeId);
  }
}

/// 记录解析了哪些分集，用来验证预取结果是否被复用。
class _RecordingRepository extends MockPlaybackRepository {
  final List<String> resolved = <String>[];

  int resolveCount(String episodeId) =>
      resolved.where((String id) => id == episodeId).length;

  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    resolved.add(episodeId);
    return super.resolve(episodeId);
  }
}

/// 1x1 透明 PNG：够 [instantiateImageCodec] 解出一帧即可。
final Uint8List _kTinyPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);
