import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dafei_network/main.dart';
import 'package:dafei_network/nodes.dart';

Future<void> loadFonts() async {
  final FontLoader a = FontLoader('DafeiSans')
    ..addFont(rootBundle.load('assets/fonts/DafeiSans.ttf'));
  await a.load();
  final File ef = File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf');
  if (ef.existsSync()) {
    final Uint8List eb = ef.readAsBytesSync();
    final FontLoader e = FontLoader('NotoColorEmoji')
      ..addFont(Future<ByteData>.value(ByteData.view(eb.buffer)));
    await e.load();
  }
  final File f = File(
      '${Platform.environment['HOME']}/workspace/flutter-sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (f.existsSync()) {
    final Uint8List bytes = f.readAsBytesSync();
    final FontLoader b = FontLoader('MaterialIcons')
      ..addFont(Future<ByteData>.value(ByteData.view(bytes.buffer)));
    await b.load();
  }
}

void main() {
  testWidgets('pages golden', (t) async {
    await t.runAsync(loadFonts);
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(const MyApp());
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await t.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(MyApp), matchesGoldenFile('goldens/home.png'));
    await t.tap(find.text('节点').last);
    await t.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(MyApp), matchesGoldenFile('goldens/nodes.png'));
    await t.tap(find.text('分流').last);
    await t.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(MyApp), matchesGoldenFile('goldens/routing.png'));
    await t.tap(find.text('我的').last);
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await t.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(MyApp), matchesGoldenFile('goldens/mine.png'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('home imported regions golden', (t) async {
    await t.runAsync(loadFonts);
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    NodeItem mk(String name, String cn, String flag) => NodeItem(
        name: name, server: 'x.example.com', port: 443, type: 'trojan',
        yaml: '', json: '', countryCn: cn, flag: flag);
    await t.pumpWidget(MyApp(initialNodes: <NodeItem>[
      mk('东京 01', '日本', '🇯🇵'), mk('大阪 02', '日本', '🇯🇵'),
      mk('洛杉矶 01', '美国', '🇺🇸'), mk('法兰克福 01', '德国', '🇩🇪'),
      mk('圣保罗 01', '巴西', '🇧🇷'), mk('悉尼 01', '澳大利亚', '🇦🇺'),
      mk('孟买 01', '印度', '🇮🇳'),
    ]));
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await t.pump(const Duration(milliseconds: 300));
    await expectLater(
        find.byType(MyApp), matchesGoldenFile('goldens/home_imported.png'));
    await t.pumpWidget(const SizedBox());
  });
}
