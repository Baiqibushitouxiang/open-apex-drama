import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';

import 'package:apexduanju/data/remote/openhongguo_service.dart';

/// 签名服务挂掉时的降级：标记一次、本次会话改用内置签名，不再反复撞它。
void main() {
  setUp(() {
    OpenhongguoService.clearSignerFallback();
  });

  test('签名服务不可用会触发降级标记', () {
    expect(OpenhongguoService.signerFallbackActive, isFalse);

    OpenhongguoService.translate(
      const OpenhongguoException(ErrorCode.signerUnavailable, 'signer down'),
    );

    expect(OpenhongguoService.signerFallbackActive, isTrue);
  });

  test('其它错误不会触发降级', () {
    OpenhongguoService.translate(
      const OpenhongguoException(ErrorCode.transport, 'offline'),
    );

    expect(OpenhongguoService.signerFallbackActive, isFalse);
  });

  test('刷新配置后可以恢复签名服务', () {
    OpenhongguoService.activateSignerFallback();
    expect(OpenhongguoService.signerFallbackActive, isTrue);

    OpenhongguoService.clearSignerFallback();

    expect(OpenhongguoService.signerFallbackActive, isFalse);
  });
}
