import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/game_day_tools.dart';

void main() {
  test(
      'calendar folds long Unicode lines at 75 octets without splitting characters',
      () {
    final title = List.filled(60, '球隊').join();
    final text = GameDayExport.calendar(
        id: 'game',
        title: title,
        start: DateTime.utc(2026),
        generatedAt: DateTime.utc(2026));
    expect(text.split('\r\n').every((line) => utf8.encode(line).length <= 75),
        isTrue);
    expect(text.replaceAll('\r\n ', ''), contains('SUMMARY:$title'));
  });

  testWidgets('calendar preview copies only after explicit export action',
      (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: GameDayTools(
                id: 'game',
                title: '比賽',
                start: DateTime.utc(2026, 11, 7),
                location: '球場'))));
    await tester.tap(find.text('行事曆資訊'));
    await tester.pumpAndSettle();
    expect(calls.where((call) => call.method == 'Clipboard.setData'), isEmpty);
    await tester.tap(find.text('複製 .ics 內容'));
    await tester.pumpAndSettle();
    final copy =
        calls.singleWhere((call) => call.method == 'Clipboard.setData');
    expect((copy.arguments as Map)['text'], contains('BEGIN:VCALENDAR'));
  });

  test('calendar export escapes content and includes exact UTC interval', () {
    final text = GameDayExport.calendar(
        id: 'game/1',
        title: '球隊,交流;賽\nBEGIN:VEVENT',
        start: DateTime.utc(2026, 11, 7, 6),
        end: DateTime.utc(2026, 11, 7, 8),
        location: '球場\\入口',
        generatedAt: DateTime.utc(2026, 10, 28));
    expect(
        text, contains('DTSTART:20261107T060000Z\r\nDTEND:20261107T080000Z'));
    expect(text, contains(r'SUMMARY:球隊\,交流\;賽\nBEGIN:VEVENT'));
    expect(text, contains(r'LOCATION:球場\\入口'));
    expect('BEGIN:VEVENT'.allMatches(text), hasLength(2));
    expect(text, isNot(contains('\r\nBEGIN:VEVENT\r\nBEGIN:VEVENT')));
  });
  test('missing end time remains unspecified and map uses escaped query', () {
    final text = GameDayExport.calendar(
        id: 'game',
        title: '比賽',
        start: DateTime.utc(2026),
        generatedAt: DateTime.utc(2026));
    expect(text, isNot(contains('DTEND')));
    final link = GameDayExport.mapLink('球場 & 入口 #2');
    expect(link.scheme, 'https');
    expect(link.host, 'www.google.com');
    expect(link.queryParameters['query'], '球場 & 入口 #2');
  });
}
