import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dafei_network/main.dart';
import 'package:dafei_network/nodes.dart';

void main() {
  testWidgets('空状态不预置国家，导入后 chips 动态生成', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('DAFEIYU OS'), findsOneWidget);
    expect(find.textContaining('还没有节点'), findsWidgets);
    expect(find.textContaining('日本'), findsNothing);
    expect(find.textContaining('美国'), findsNothing);
    expect(find.textContaining('导入订阅'), findsWidgets);
    expect(find.textContaining('应急节点'), findsWidgets);
    await tester.pumpWidget(const SizedBox());

    NodeItem mk(String name, String cn, String flag) => NodeItem(
        name: name, server: 'x.example.com', port: 443, type: 'trojan',
        yaml: '', json: '', countryCn: cn, flag: flag);
    await tester.pumpWidget(MyApp(initialNodes: <NodeItem>[
      mk('东京 01', '日本', '🇯🇵'),
      mk('法兰克福 01', '德国', '🇩🇪'),
    ]));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('日本 · 1'), findsOneWidget);
    expect(find.textContaining('德国 · 1'), findsOneWidget);
    // 选中 != 连接：点了地区仍是未连接。
    await tester.tap(find.textContaining('日本 · 1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('未连接，点开关连接', findRichText: true),
        findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
}
