import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/app_theme.dart';

void main() {
  test('light tokens carry the scoreboard palette', () {
    final theme = appTheme(Brightness.light);
    final tokens = theme.extension<AppVisualTokens>()!;

    expect(theme.colorScheme.primary, appBrandNavy);
    expect(tokens.accent, appStitchRed);
    expect(tokens.hero, appBrandNavy);
    expect(tokens.highlight, appBrandGold);
    expect(tokens.canvas, const Color(0xfff4f2ed));
    expect(tokens.surface, const Color(0xffffffff));
    expect(tokens.text, const Color(0xff101828));
    expect(tokens.muted, const Color(0xff5b6472));
    expect(tokens.border, const Color(0xffe4e0d8));
    expect(tokens.success, const Color(0xff17653f));
    expect(tokens.warning, const Color(0xff8a5a12));
    expect(tokens.danger, const Color(0xffa32c21));
  });

  test('numeric style uses the bundled condensed family', () {
    final style = appNumericStyle(size: 28);
    expect(style.fontFamily, appNumericFontFamily);
    expect(style.fontWeight, FontWeight.w500);
  });

  test('dark tokens are a readable derivation rather than light constants', () {
    final light = appTheme(Brightness.light).extension<AppVisualTokens>()!;
    final dark = appTheme(Brightness.dark).extension<AppVisualTokens>()!;

    expect(dark.canvas, isNot(light.canvas));
    expect(dark.surface, isNot(light.surface));
    expect(dark.text.computeLuminance(),
        greaterThan(dark.canvas.computeLuminance()));
    expect(dark.success, isNot(light.success));
    expect(dark.warning, isNot(light.warning));
    expect(dark.danger, isNot(light.danger));
  });

  testWidgets('shared components preserve semantics and minimum action target',
      (tester) async {
    var tapped = false;
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: Scaffold(
        body: ListView(children: [
          const AppPageTitle(title: '最近賽事'),
          const AppStatusBadge(
            label: '已確認',
            tone: AppStatusTone.success,
          ),
          const AppNoticePanel(title: '離線', message: '資料唯讀且可能過期'),
          AppSurfaceCard(
            semanticLabel: '開啟賽事',
            onTap: () => tapped = true,
            child: const Text('賽事卡'),
          ),
        ]),
      ),
    ));

    expect(tester.getSemantics(find.text('最近賽事')).flagsCollection.isHeader,
        isTrue);
    expect(tester.getSemantics(find.byType(AppStatusBadge)).label, '已確認');
    expect(
        tester.getSemantics(find.byType(AppNoticePanel)).label, '離線，資料唯讀且可能過期');
    final action = tester.getSemantics(find.bySemanticsLabel('開啟賽事'));
    expect(action.flagsCollection.isButton, isTrue);
    expect(tester.getSize(find.bySemanticsLabel('開啟賽事')).height,
        greaterThanOrEqualTo(44));
    await tester.tap(find.bySemanticsLabel('開啟賽事'));
    expect(tapped, isTrue);
  });

  testWidgets('status badge wraps on narrow screens with large text',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: const MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: 110,
              child: AppStatusBadge(label: '暫時無法確認'),
            ),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(tester.getSemantics(find.byType(AppStatusBadge)).label, '暫時無法確認');
  });

  testWidgets('shared components remain usable with large text scale',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.dark),
      home: const MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Scaffold(
          body: SingleChildScrollView(
            child: AppNoticePanel(
              title: '重要提醒',
              message: '這段內容必須在放大文字時完整閱讀。',
            ),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('這段內容必須在放大文字時完整閱讀。'), findsOneWidget);
  });

  testWidgets('swiping in from the left edge goes back a page', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('second page')),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('second page'), findsOneWidget);

    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(400, 0));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.text('second page'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.android, TargetPlatform.iOS}));
}
