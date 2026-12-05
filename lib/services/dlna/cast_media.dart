import '../../models/playback.dart';

/// 交给电视播放的一路流：电视从本机代理拉取，代理再回源。
class CastMedia {
  const CastMedia({
    required this.upstream,
    this.backupUpstream,
    this.contentKeyHex = '',
    this.hls = false,
    this.duration = Duration.zero,
  });

  final Uri upstream;
  final Uri? backupUpstream;

  /// 这一集的时长（解析结果给的）；判断「播完了」时用它兜底。
  final Duration duration;

  /// CENC 内容密钥（小写十六进制）；明文流为空。
  final String contentKeyHex;
  final bool hls;

  bool get encrypted => contentKeyHex.isNotEmpty;

  String get extension => hls ? 'm3u8' : 'mp4';

  String get mime => hls ? 'application/vnd.apple.mpegurl' : 'video/mp4';

}

/// 电视端能播的流：有地址、本机可解码、不是独立音轨的分段流。
///
/// 加密流还要求拿到了密钥且是单文件 CENC（加密的 HLS 是另一种方案，
/// 本机代理不解密，电视也解不了）。
StreamInfo? castableStream(StreamInfo stream, PlaybackBundle bundle) {
  if (stream.url.isEmpty || stream.undecodable || stream.dash) {
    return null;
  }
  if (!stream.protected) {
    return stream;
  }
  final bool cenc = stream.encryption.isEmpty || stream.encryption == 'cenc-aes-ctr';
  if (stream.hls || !cenc || !bundle.hasKey) {
    return null;
  }
  return stream;
}

/// 挑选投屏用的一路：沿用用户选定的清晰度，其次对电视最友好的排序——
/// 明文优先于加密、单文件优先于 HLS、同档位下 H.264 优先于其他编码
/// （老电视往往只硬解 H.264），最后才比分辨率。
StreamInfo? pickCastStream(PlaybackBundle bundle, {String? preferred}) {
  final List<StreamInfo> candidates = <StreamInfo>[
    for (final StreamInfo s in bundle.streams)
      if (castableStream(s, bundle) != null) s,
  ];
  if (candidates.isEmpty) {
    return null;
  }
  if (preferred != null && preferred.isNotEmpty) {
    for (final StreamInfo s in candidates) {
      if (s.definition == preferred) {
        return s;
      }
    }
  }
  candidates.sort((StreamInfo a, StreamInfo b) {
    int rank(StreamInfo s) => (s.protected ? 2 : 0) + (s.hls ? 1 : 0);
    final int byProtection = rank(a).compareTo(rank(b));
    if (byProtection != 0) {
      return byProtection;
    }
    if (_h264(a) != _h264(b)) {
      return _h264(a) ? -1 : 1;
    }
    return b.height.compareTo(a.height);
  });
  return candidates.first;
}

bool _h264(StreamInfo s) =>
    s.codec == 'h264' || s.codec == 'avc' || s.codec == 'avc1';

/// 由解析结果拼出投屏媒体；没有可投的流返回 null。
CastMedia? castMediaFor(PlaybackBundle bundle, {String? preferred}) {
  final StreamInfo? stream = pickCastStream(bundle, preferred: preferred);
  if (stream == null) {
    return null;
  }
  final Uri? upstream = Uri.tryParse(stream.url);
  if (upstream == null) {
    return null;
  }
  final Uri? backup = stream.backupUrl.isEmpty ? null : Uri.tryParse(stream.backupUrl);
  return CastMedia(
    upstream: upstream,
    backupUpstream: backup,
    contentKeyHex: stream.protected ? bundle.contentKeyHex : '',
    hls: stream.hls,
    duration: Duration(seconds: bundle.durationSeconds),
  );
}
