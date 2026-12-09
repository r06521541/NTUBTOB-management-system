import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// User-initiated exports of displayed data; no network or durable storage.
class GameDayExport {
  static Iterable<String> _fold(String line) sync* {
    var current = '', bytes = 0;
    for (final rune in line.runes) {
      final character = String.fromCharCode(rune);
      final count = utf8.encode(character).length;
      if (bytes + count > 75) {
        yield current;
        current = ' ';
        bytes = 1;
      }
      current += character;
      bytes += count;
    }
    yield current;
  }

  static String _escape(String value) => value
      .replaceAll('\\', '\\\\')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\n', r'\n')
      .replaceAll(';', r'\;')
      .replaceAll(',', r'\,');
  static String _utc(DateTime date) =>
      '${date.toUtc().toIso8601String().split('.').first.replaceAll('-', '').replaceAll(':', '')}Z';
  static String calendar(
          {required String id,
          required String title,
          required DateTime start,
          DateTime? end,
          String? location,
          required DateTime generatedAt}) =>
      [
        'BEGIN:VCALENDAR',
        'VERSION:2.0',
        'PRODID:-//NTUBTOB//Mobile Preview//ZH',
        'BEGIN:VEVENT',
        'UID:${Uri.encodeComponent(id)}@ntubtob.local',
        'DTSTAMP:${_utc(generatedAt)}',
        'DTSTART:${_utc(start)}',
        if (end != null && end.isAfter(start)) 'DTEND:${_utc(end)}',
        'SUMMARY:${_escape(title)}',
        if (location != null) 'LOCATION:${_escape(location)}',
        'END:VEVENT',
        'END:VCALENDAR',
        '',
      ].expand(_fold).join('\r\n');
  static Uri mapLink(String location) => Uri.https(
      'www.google.com', '/maps/search/', {'api': '1', 'query': location});
}

class GameDayTools extends StatelessWidget {
  const GameDayTools(
      {super.key,
      required this.id,
      required this.title,
      required this.start,
      this.end,
      this.location});
  final String id, title;
  final DateTime start;
  final DateTime? end;
  final String? location;
  Future<void> _copy(BuildContext context, String text, String message) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } on Object {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('無法複製，請稍後再試。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 8, runSpacing: 4, children: [
        if (location != null && location!.trim().isNotEmpty)
          TextButton.icon(
              icon: const Icon(Icons.map_outlined),
              label: const Text('複製地圖連結'),
              onPressed: () => _copy(
                  context,
                  GameDayExport.mapLink(location!).toString(),
                  '已複製場地地圖連結，可貼到瀏覽器開啟。')),
        TextButton.icon(
            icon: const Icon(Icons.event_outlined),
            label: const Text('行事曆資訊'),
            onPressed: () => showDialog<void>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                      title: const Text('行事曆資訊'),
                      content: SingleChildScrollView(
                          child: SelectableText(
                              '$title\n${MaterialLocalizations.of(context).formatFullDate(start.toLocal())} ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(start.toLocal()))}\n${location ?? '場地待定'}\n\n可複製 iCalendar 內容，存成 .ics 檔後匯入行事曆。此操作不會自動新增行程。')),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(dialogContext),
                            child: const Text('關閉')),
                        FilledButton(
                            onPressed: () => _copy(
                                context,
                                GameDayExport.calendar(
                                    id: id,
                                    title: title,
                                    start: start,
                                    end: end,
                                    location: location,
                                    generatedAt: DateTime.now()),
                                '已複製 iCalendar 內容。'),
                            child: const Text('複製 .ics 內容'))
                      ],
                    ))),
      ]);
}
