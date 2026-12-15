import 'package:flutter_test/flutter_test.dart';
import 'package:dafei_network/nodes.dart';
void main() {
  test('地区按节点名动态识别，不预置', () {
    expect(detectRegion('🇯🇵 东京 01').$1, '日本');
    expect(detectRegion('🇩🇪 Frankfurt').$1, '德国');
    expect(detectRegion('US Los Angeles 2').$1, '美国');
    expect(detectRegion('巴西 圣保罗').$1, '巴西');
    expect(detectRegion('随便一个节点').$1, '未知地区');
    final r = parseImport(
        'trojan://pw@a.example.com:443#%F0%9F%87%AF%F0%9F%87%B5%20Tokyo\n'
        'trojan://pw@b.example.com:443#%F0%9F%87%A9%F0%9F%87%AA%20Berlin');
    expect(r.nodes.map((n) => n.countryCn), containsAll(['日本', '德国']));
  });
}
