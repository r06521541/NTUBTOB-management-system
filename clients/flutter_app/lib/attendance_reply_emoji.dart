import 'integration.dart';

// Keep these symbols aligned with the LINE reply template.
String attendanceReplyEmoji(AttendanceReply? reply) => switch (reply) {
      AttendanceReply.attending => '⭕',
      AttendanceReply.notAttending => '❌',
      AttendanceReply.arrivingLate => '😅',
      AttendanceReply.leavingEarly => '👋',
      AttendanceReply.undecided => '🤔',
      null => '❓',
    };
