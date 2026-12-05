import 'dart:math';

/// 生成转发地址里的随机 token：32 位十六进制，每次投屏换一个。
String castToken() {
  final Random random = Random.secure();
  final StringBuffer buffer = StringBuffer();
  for (int i = 0; i < 16; i++) {
    buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// 路径必须是 `/cast/<token>.<ext>`（token 之后允许带后缀）。
bool isCastPath(String path, String token) {
  if (!path.startsWith('/cast/')) {
    return false;
  }
  final String name = path.substring('/cast/'.length);
  final int dot = name.indexOf('.');
  return (dot < 0 ? name : name.substring(0, dot)) == token;
}
