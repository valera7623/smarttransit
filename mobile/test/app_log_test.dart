import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/core/app_log.dart';

void main() {
  test('recent errors stay bounded', () {
    AppLog.recent.clear();
    for (var i = 0; i < 30; i++) {
      AppLog.error('feed', 'fail $i');
    }
    expect(AppLog.recent.length, AppLog.limit);
    expect(AppLog.recent.last, contains('fail 29'));
    expect(AppLog.recent.first, contains('fail 10'));
  });
}
