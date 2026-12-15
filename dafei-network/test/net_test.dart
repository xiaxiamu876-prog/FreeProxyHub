import 'package:flutter_test/flutter_test.dart';
import 'package:dafei_network/net.dart';

void main() {
  test('11 services with https urls', () {
    expect(kServiceProbes.length, 11);
    expect(kServiceProbes.values.every((u) => u.url.startsWith('https://')), isTrue);
  });
  test('windows kernel absent on linux', () {
    expect(WindowsKernel().running, isFalse);
  });
}
