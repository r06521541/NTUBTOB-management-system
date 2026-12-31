import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/membership_admin.dart';
import 'package:ntubtob_portal/pending_review.dart';

import 'basic_app_test.dart' show QueueTransport, apiFor;

class FakeMembershipAdmin implements MembershipAdminClient {
  FakeMembershipAdmin({this.admin = true, this.failNext});
  final bool admin;
  String? failNext;
  final calls = <(String, String, Map<String, Object?>)>[];
  int loads = 0;

  @override
  Future<bool> isAdmin() async => admin;

  @override
  Future<MembershipDirectory> load() async {
    loads++;
    return MembershipDirectory(
      people: [
        const MembershipPerson(
          personId: 'person_1',
          name: '王正式',
          displayName: '小王',
          status: 'active',
          accessLevel: 'basic',
          member: true,
          attendancePaused: true,
          qualifications: [
            MembershipQualification(
                qualification: 'team_player', state: 'active'),
          ],
        ),
        MembershipPerson(
          personId: 'person_2',
          name: '林客座',
          displayName: '阿林',
          status: 'active',
          accessLevel: 'basic',
          member: false,
          qualifications: [
            MembershipQualification(
              qualification: 'guest_player',
              state: 'active',
              validFrom: DateTime.utc(2026, 8, 31, 16),
              validUntil: DateTime.utc(2027, 2, 28, 16),
              version: 3,
            ),
          ],
        ),
        const MembershipPerson(
          personId: 'person_3',
          name: '甲離隊',
          displayName: '甲',
          status: 'inactive',
          accessLevel: 'basic',
          member: true,
          qualifications: [],
        ),
      ],
      pendingIdentities: const [
        PendingIdentity(
            identityId: 'identity_9',
            provider: 'line',
            nickname: '新申請者',
            stale: false),
      ],
      memberTargets: const [MemberTarget(50, '王正式')],
      identityWritesEnabled: true,
    );
  }

  void _maybeFail() {
    final message = failNext;
    if (message != null) {
      failNext = null;
      throw MembershipActionException(message);
    }
  }

  @override
  Future<void> changeAttendancePause(String personId, bool paused) async {
    _maybeFail();
    calls.add(('pause', personId, {'paused': paused}));
  }

  @override
  Future<void> changeQualification(String personId,
      {required String action,
      required String qualification,
      required String reason,
      DateTime? validFrom,
      DateTime? validUntil}) async {
    _maybeFail();
    calls.add((
      'qualification',
      personId,
      {'action': action, 'qualification': qualification, 'reason': reason}
    ));
  }

  @override
  Future<void> changeGuest(String personId,
      {required String action,
      required int expectedVersion,
      required String reason,
      DateTime? validFrom,
      DateTime? validUntil}) async {
    _maybeFail();
    calls.add((
      'guest',
      personId,
      {
        'action': action,
        'expected_version': expectedVersion,
        'reason': reason,
      }
    ));
  }

  @override
  Future<void> approveIdentity(String identityId,
      {required String kind,
      required String reason,
      int? memberId,
      String? displayName,
      List<String> qualifications = const []}) async {
    _maybeFail();
    calls.add((
      'approve',
      identityId,
      {'kind': kind, 'member_id': memberId, 'reason': reason}
    ));
  }

  final conversation = [
    PendingReviewMessage(
        'message_1', 'applicant', '我是新來的阿明', DateTime.utc(2026, 12, 20), false),
  ];

  @override
  Future<List<PendingReviewMessage>> reviewMessages(String identityId) async {
    _maybeFail();
    return List.of(conversation);
  }

  @override
  Future<List<PendingReviewMessage>> replyToApplicant(
      String identityId, String body) async {
    _maybeFail();
    calls.add(('reply', identityId, {'body': body}));
    conversation.add(PendingReviewMessage(
        'message_2', 'admin', body, DateTime.utc(2026, 12, 20, 1), false));
    return List.of(conversation);
  }
}

Future<void> _pumpAccount(WidgetTester tester, MembershipAdminClient client,
    {bool online = true}) async {
  final api = await apiFor(QueueTransport(), MemoryStore());
  await tester.pumpWidget(MaterialApp(
    home: BasicGamesView(
      api: api,
      person: const Person('person_8', 'Admin', ['games:read']),
      games: const [],
      online: online,
      lastSyncedAt: DateTime.utc(2026),
      membershipAdmin: client,
    ),
  ));
  await tester.tap(find.byKey(const ValueKey('home-tab-account')));
  await tester.pumpAndSettle();
}

Future<void> _giveReason(WidgetTester tester, String reason) async {
  await tester.enterText(
      find.byKey(const ValueKey('membership-reason')), reason);
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('membership-reason-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('only administrators see membership management in 我的',
      (tester) async {
    await _pumpAccount(tester, FakeMembershipAdmin(admin: false));
    expect(find.byKey(const ValueKey('membership-admin-entry')), findsNothing);

    // Offline the server is never asked.
    await _pumpAccount(tester, FakeMembershipAdmin(), online: false);
    expect(find.byKey(const ValueKey('membership-admin-entry')), findsNothing);
  });

  testWidgets('admin filters people and revokes a guest with a reason',
      (tester) async {
    final client = FakeMembershipAdmin();
    await _pumpAccount(tester, client);
    await tester.tap(find.byKey(const ValueKey('membership-admin-entry')));
    await tester.pumpAndSettle();

    // Inactive people are hidden until asked for.
    expect(find.text('王正式'), findsOneWidget);
    expect(find.text('甲離隊'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('membership-filter-guest')));
    await tester.pumpAndSettle();
    expect(find.text('王正式'), findsNothing);
    expect(find.text('林客座'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('membership-filter-inactive')));
    await tester.pumpAndSettle();
    expect(find.text('甲離隊'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('membership-filter-all')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('membership-person-person_2')));
    await tester.pumpAndSettle();
    expect(find.text('期間 2026/9/1 – 2027/2/28'), findsOneWidget);
    // A non-Member guest cannot be given team_player here.
    expect(find.byKey(const ValueKey('membership-guest-grant')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('membership-guest-revoke')));
    await tester.pumpAndSettle();
    // Too short a reason cannot be confirmed.
    await tester.enterText(
        find.byKey(const ValueKey('membership-reason')), '短');
    await tester.pump();
    expect(
        tester
            .widget<FilledButton>(
                find.byKey(const ValueKey('membership-reason-confirm')))
            .onPressed,
        isNull);
    await _giveReason(tester, '本季結束');

    final call = client.calls.single;
    expect((call.$1, call.$2), ('guest', 'person_2'));
    expect(
        call.$3, {'action': 'revoke', 'expected_version': 3, 'reason': '本季結束'});
    // Back on the list, which reloads.
    expect(find.byKey(const ValueKey('membership-search')), findsOneWidget);
    expect(client.loads, 2);
  });

  testWidgets('admin sees who is paused and resumes them', (tester) async {
    final client = FakeMembershipAdmin();
    await _pumpAccount(tester, client);
    await tester.tap(find.byKey(const ValueKey('membership-admin-entry')));
    await tester.pumpAndSettle();
    expect(find.text('暫停提醒'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('membership-person-person_1')));
    await tester.pumpAndSettle();
    expect(find.text('已暫停'), findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey('membership-attendance-pause-toggle')));
    await tester.pumpAndSettle();
    final call = client.calls.single;
    expect((call.$1, call.$2), ('pause', 'person_1'));
    expect(call.$3, {'paused': false});
    expect(find.byKey(const ValueKey('membership-search')), findsOneWidget);
    expect(client.loads, 2);

    // An older backend does not report it, so there is nothing to switch.
    await tester.tap(find.byKey(const ValueKey('membership-person-person_2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('membership-attendance-pause')),
        findsNothing);
  });

  test('the pause is sent to the person route and read from the directory',
      () async {
    final transport = QueueTransport()
      ..responses.addAll(const [
        ApiResponse(200, {'person_id': 'person_1', 'paused': true}),
        ApiResponse(403, null),
      ]);
    final api = await apiFor(transport, MemoryStore());
    final client = SessionMembershipAdminClient(api.session, random: Random(1));
    await client.changeAttendancePause('person_1', true);
    final call = transport.calls.last;
    expect(
        (call.$1, call.$2), ('PUT', '/admin/people/person_1/attendance-pause'));
    expect(call.$4, {'paused': true});
    await expectLater(client.changeAttendancePause('person_1', true),
        throwsA(isA<MembershipActionException>()));
    final json = {
      'person_id': 'person_1',
      'name': '王正式',
      'display_name': '小王',
      'status': 'active',
      'access_level': 'basic',
      'member': true,
      'qualifications': <Object>[],
    };
    expect(MembershipPerson.fromJson(json).attendancePaused, isNull);
    expect(
        MembershipPerson.fromJson({...json, 'attendance_paused': true})
            .attendancePaused,
        isTrue);
  });

  testWidgets('a refused change stays on the person page with the reason',
      (tester) async {
    final client = FakeMembershipAdmin(failNext: '資料已被更新或狀態不允許，請重新整理後再試');
    await tester.pumpWidget(MaterialApp(
      home: MembershipPersonPage(
        client: client,
        person: (await client.load()).people.first,
      ),
    ));
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('membership-staff-grant')), 200);
    await tester.tap(find.byKey(const ValueKey('membership-staff-grant')));
    await tester.pumpAndSettle();
    await _giveReason(tester, '協助記錄');
    expect(find.text('資料已被更新或狀態不允許，請重新整理後再試'), findsOneWidget);
    expect(find.byType(MembershipPersonPage), findsOneWidget);
    expect(client.calls, isEmpty);
  });

  testWidgets('admin links a pending applicant to an existing Member',
      (tester) async {
    final client = FakeMembershipAdmin();
    await tester
        .pumpWidget(MaterialApp(home: MembershipAdminPage(client: client)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('membership-pending-tab')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('membership-identity-identity_9')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('identity-approve')));
    await tester.pumpAndSettle();

    final submit = find.byKey(const ValueKey('approval-submit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('approval-member-50')));
    await tester.enterText(
        find.byKey(const ValueKey('approval-reason')), '本人確認');
    await tester.pump();
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    final call = client.calls.single;
    expect((call.$1, call.$2), ('approve', 'identity_9'));
    expect(call.$3, {'kind': 'member', 'member_id': 50, 'reason': '本人確認'});
    expect(find.text('已核准'), findsOneWidget);
  });

  testWidgets('admin reads the applicant conversation and replies',
      (tester) async {
    final client = FakeMembershipAdmin();
    await tester
        .pumpWidget(MaterialApp(home: MembershipAdminPage(client: client)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('membership-pending-tab')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('membership-identity-identity_9')));
    await tester.pumpAndSettle();

    expect(find.text('我是新來的阿明'), findsOneWidget);
    expect(find.text('申請者'), findsOneWidget);
    final send = find.byKey(const ValueKey('identity-reply-send'));
    expect(tester.widget<IconButton>(send).onPressed, isNull);
    await tester.enterText(
        find.byKey(const ValueKey('identity-reply')), ' 歡迎！你是哪一屆的？ ');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();

    final call = client.calls.single;
    expect((call.$1, call.$2), ('reply', 'identity_9'));
    expect(call.$3, {'body': '歡迎！你是哪一屆的？'});
    expect(find.text('歡迎！你是哪一屆的？'), findsOneWidget);
    expect(find.text('你'), findsOneWidget);
    // The box is cleared for the next message.
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('identity-reply')))
            .controller!
            .text,
        isEmpty);
  });

  testWidgets('a refused reply keeps the text and says why', (tester) async {
    final client = FakeMembershipAdmin();
    await tester.pumpWidget(MaterialApp(
      home: PendingIdentityPage(
        client: client,
        identity: const PendingIdentity(
            identityId: 'identity_9',
            provider: 'google',
            nickname: 'App 審核碼',
            stale: false),
        targets: const [],
        writesEnabled: true,
      ),
    ));
    await tester.pumpAndSettle();
    client.failNext = '目前未開放身分審核，請稍後再試';
    await tester.enterText(find.byKey(const ValueKey('identity-reply')), '哈囉');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('identity-reply-send')));
    await tester.pumpAndSettle();
    expect(find.text('目前未開放身分審核，請稍後再試'), findsOneWidget);
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('identity-reply')))
            .controller!
            .text,
        '哈囉');
  });

  for (final (provider, nickname, prefilled) in const [
    ('apple', 'Apple 申請者 #9', ''),
    ('line', '阿明', '阿明'),
  ]) {
    testWidgets('approving a $provider applicant prefills only a real name',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: PendingIdentityPage(
          client: FakeMembershipAdmin(),
          identity: PendingIdentity(
              identityId: 'identity_9',
              provider: provider,
              nickname: nickname,
              stale: false),
          targets: const [],
          writesEnabled: true,
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('identity-approve')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('非隊員'));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<TextField>(
                  find.byKey(const ValueKey('approval-display-name')))
              .controller!
              .text,
          prefilled);
    });
  }

  testWidgets('the approval sheet can be left without deciding',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: PendingIdentityPage(
        client: FakeMembershipAdmin(),
        identity: const PendingIdentity(
            identityId: 'identity_9',
            provider: 'line',
            nickname: '新申請者',
            stale: false),
        targets: const [],
        writesEnabled: true,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('identity-approve')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('approval-later')));
    await tester.tap(find.byKey(const ValueKey('approval-later')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('approval-submit')), findsNothing);
    // Back on the conversation, nothing decided.
    expect(find.byKey(const ValueKey('identity-approve')), findsOneWidget);
    expect(find.byKey(const ValueKey('identity-reply')), findsOneWidget);
  });

  testWidgets('without identity maintenance the conversation is read-only',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: PendingIdentityPage(
        client: FakeMembershipAdmin(),
        identity: const PendingIdentity(
            identityId: 'identity_9',
            provider: 'line',
            nickname: '新申請者',
            stale: false),
        targets: const [],
        writesEnabled: false,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('我是新來的阿明'), findsOneWidget);
    expect(find.byKey(const ValueKey('identity-conversation-readonly')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('identity-reply')), findsNothing);
    expect(find.byKey(const ValueKey('identity-approve')), findsNothing);
  });

  test('session client reads and replies to the conversation', () async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    final client = SessionMembershipAdminClient(api.session, random: Random(1));
    const message = {
      'id': 'message_1',
      'sender': 'applicant',
      'body': '嗨',
      'created_at': '2026-12-20T00:00:00Z',
      'redacted': false,
    };
    transport.responses.add(const ApiResponse(200, {
      'identity_id': 'identity_9',
      'messages': [message]
    }));
    final read = await client.reviewMessages('identity_9');
    expect(read.single.body, '嗨');
    expect(transport.calls.last.$2, '/admin/identities/identity_9/messages');

    transport.responses.add(const ApiResponse(200, {
      'identity_id': 'identity_9',
      'messages': [message]
    }));
    await client.replyToApplicant('identity_9', '歡迎');
    final (method, path, _, body) = transport.calls.last;
    expect((method, path), ('POST', '/admin/identities/identity_9/messages'));
    expect(body!['body'], '歡迎');
    expect(body['request_id'], startsWith('app-'));

    transport.responses.add(const ApiResponse(503, {
      'error': {'code': 'maintenance_unavailable'}
    }));
    await expectLater(client.replyToApplicant('identity_9', '歡迎'),
        throwsA(isA<MembershipActionException>()));
  });

  test('session client sends audited bodies with a fresh request id', () async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    final client = SessionMembershipAdminClient(api.session, random: Random(1));
    transport.responses.add(const ApiResponse(200, {'changed': true}));
    await client.changeGuest('person_2',
        action: 'grant',
        expectedVersion: 0,
        reason: '新客座',
        validFrom: DateTime(2026, 12, 20),
        validUntil: DateTime(2027, 1, 5));
    final (method, path, _, body) = transport.calls.last;
    expect(method, 'POST');
    expect(path, '/admin/people/person_2/guest');
    expect(body!['valid_from'], '2026-12-20');
    expect(body['valid_until'], '2027-01-05');
    expect(body['expected_version'], 0);
    expect(body['request_id'], startsWith('app-'));

    transport.responses.add(const ApiResponse(409, {
      'error': {'code': 'state_conflict'}
    }));
    await expectLater(
      client.changeQualification('person_2',
          action: 'grant', qualification: 'staff', reason: '協助比賽'),
      throwsA(isA<MembershipActionException>()
          .having((error) => error.message, 'message', contains('重新整理'))),
    );
  });
}
