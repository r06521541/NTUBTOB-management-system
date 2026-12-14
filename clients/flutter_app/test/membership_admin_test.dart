import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/membership_admin.dart';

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

  testWidgets('a refused change stays on the person page with the reason',
      (tester) async {
    final client = FakeMembershipAdmin(failNext: '資料已被更新或狀態不允許，請重新整理後再試');
    await tester.pumpWidget(MaterialApp(
      home: MembershipPersonPage(
        client: client,
        person: (await client.load()).people.first,
      ),
    ));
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
