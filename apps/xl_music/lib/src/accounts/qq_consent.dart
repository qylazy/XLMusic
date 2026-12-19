import 'dart:async';

import 'connection.dart';
import 'models.dart';

// The native window has a 90-second deadline. Leave time for its reply.
const qqConsentReplyLimit = Duration(seconds: 100);

const qqConsentRequired = AccountException(
  AccountErrorCode.invalidResponse,
  'QQ 互联仍需授权（Q02），当前应用无法在本次扫码中继续授权。',
);
const qqConsentTimeout = AccountException(
  AccountErrorCode.timeout,
  'QQ 互联授权窗口已超时，请重新发起扫码。',
);
const qqConsentInvalidCallback = AccountException(
  AccountErrorCode.invalidResponse,
  'QQ 互联授权窗口未返回有效结果，请重新发起扫码。',
);

final class QqConsent {
  const QqConsent({required this._nativeCall});

  final AccountNativeCall _nativeCall;

  Future<String> authorize({
    required AccountOperation operation,
    required String attempt,
    required String state,
    required String ui,
    required String page,
    required List<Map<String, Object>> cookies,
  }) async {
    operation.check();
    var cancellationSent = false;
    void cancel() {
      if (cancellationSent) return;
      cancellationSent = true;
      unawaited(_cancel(attempt));
    }

    final removeCancel = operation.onCancel(cancel);
    final deadline = Timer(
      qqConsentReplyLimit,
      () => operation.cancel(qqConsentTimeout),
    );
    final Object? result;
    try {
      result = await operation.wait(
        _nativeCall('authorize', {
          'attempt': attempt,
          'state': state,
          'ui': ui,
          'page': page,
          'cookies': cookies,
        }),
      );
      operation.check();
    } on AccountException catch (error) {
      operation.check();
      if (error.code == AccountErrorCode.timeout) cancel();
      rethrow;
    } finally {
      deadline.cancel();
      removeCancel();
    }

    if (result == null) {
      cancel();
      throw const AccountException(AccountErrorCode.cancelled, '已关闭 QQ 互联授权窗口');
    }
    if (result is! String || result.isEmpty || result.length > 8192) {
      throw qqConsentInvalidCallback;
    }
    return result;
  }

  Future<void> _cancel(String attempt) async {
    try {
      await _nativeCall('cancel', {'attempt': attempt});
    } catch (_) {
      // A closing or older native host may no longer have this attempt.
    }
  }
}
