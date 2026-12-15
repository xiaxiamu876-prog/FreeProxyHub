import 'package:dafei_network/nodes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parse vless link', () {
    final r = parseImport(
        'vless://11111111-2222-3333-4444-555555555555@example.com:443?security=tls&type=ws&host=example.com&path=%2Fws#Tokyo');
    expect(r.nodes.length, 1);
    expect(r.nodes.first.name, 'Tokyo');
    expect(r.nodes.first.yaml, contains('type: vless'));
    expect(r.nodes.first.json, contains('"type":"vless"'));
  });
  test('parse subscription url', () {
    final r = parseImport('https://example.com/sub?token=x');
    expect(r.subUrl, startsWith('https://'));
  });
  test('empty import honest', () {
    expect(parseImport('').nodes, isEmpty);
  });
}
