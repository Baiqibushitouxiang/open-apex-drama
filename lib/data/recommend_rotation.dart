/// 推荐轮转：用稳定的字符串哈希决定从候选池的哪里开始取，
/// 让「同一部剧的结果稳定、不同剧看到不同的一组」。
library;

/// FNV-1a：跨进程稳定的字符串哈希。
///
/// `String.hashCode` 不保证跨运行一致，用它做轮转起点会让同一部剧
/// 在不同次启动后看到完全不同的推荐。
int stableHash(String value) {
  int hash = 0x811c9dc5;
  for (final int unit in value.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

/// 以 [seed] 的哈希为起点，把 [pool] 环形展开（长度不变）。
List<T> rotateFrom<T>(List<T> pool, String seed) {
  if (pool.isEmpty) {
    return const <Never>[];
  }
  final int start = stableHash(seed) % pool.length;
  return <T>[
    for (int i = 0; i < pool.length; i++) pool[(start + i) % pool.length],
  ];
}

/// 从 [lastIndex] 的下一条开始环形重排，用于「接着上次往下刷」的连续流；
/// [lastIndex] 为负（没有记忆点）或越界（内容换过了）时退回 [rotateFrom]。
List<T> resumeFrom<T>(
  List<T> items, {
  required int lastIndex,
  required String fallbackSeed,
}) {
  if (items.length < 2) {
    return items;
  }
  if (lastIndex < 0 || lastIndex >= items.length) {
    return rotateFrom(items, fallbackSeed);
  }
  return <T>[
    ...items.sublist(lastIndex + 1),
    ...items.sublist(0, lastIndex + 1),
  ];
}
