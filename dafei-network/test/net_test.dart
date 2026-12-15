import 'package:flutter_test/flutter_test.dart';
import 'package:dafei_network/net.dart';

void main() {
  test('11 services with https urls', () {
    expect(kServiceUrls.length, 11);
    expect(kServiceUrls.values.every((u) => u.startsWith('https://')), isTrue);
  });
  test('windows kernel absent on linux', () {
    expect(WindowsKernel().running, isFalse);
  });
}
