import 'package:flutter_test/flutter_test.dart';
import 'package:saha_elektrik/core/update/update_service.dart';

void main() {
  test('etiketten derleme numarası', () {
    expect(ReleaseInfo.buildFromTag('v1.0.12'), 12);
    expect(ReleaseInfo.buildFromTag('v1.0.7'), 7);
    expect(ReleaseInfo.buildFromTag('beta'), 0);
  });

  test('sürüm JSON ayrıştırma: APK varlığı bulunur', () {
    final r = ReleaseInfo.fromJson({
      'tag_name': 'v1.0.15',
      'name': 'Saha Elektrik v1.0.15',
      'assets': [
        {'name': 'notlar.txt', 'url': 'https://x/1', 'size': 10},
        {'name': 'SahaElektrik-15.apk', 'url': 'https://api.github.com/assets/2', 'size': 9000000},
      ],
    });
    expect(r.build, 15);
    expect(r.apkUrl, 'https://api.github.com/assets/2');
    expect(r.apkSize, 9000000);
  });
}
