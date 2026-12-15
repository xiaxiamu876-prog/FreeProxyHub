import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dafei_network/main.dart';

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
  testWidgets('home full scroll golden', (t) async {
    await t.runAsync(loadFonts);
    // Tall viewport so below-the-fold cards (capsules/scene/power/exit/
    // services) are actually in frame — the 390x844 shot cannot show them.
    t.view.physicalSize = const Size(390, 3600);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(const MyApp());
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('场景模式'), findsWidgets);
    expect(find.text('自动守护'), findsOneWidget);
    expect(find.text('当前出口'), findsOneWidget);
    expect(find.text('一键测速（11 个服务）'), findsOneWidget);
    await expectLater(
        find.byType(MyApp), matchesGoldenFile('goldens/home_full.png'));
    await t.pumpWidget(const SizedBox());
  });
}
