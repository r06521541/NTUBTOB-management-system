import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';

const _code = 'fictional-review-code-0001';

(ReviewCodeLoginCoordinator, SessionController, MemoryStore, List<http.Request>)
    _login(int status, Object? body) {
  final requests = <http.Request>[];
  final client = MockClient((request) async {
    requests.add(request);
    return http.Response(body == null ? '' : jsonEncode(body), status);
  });
  final api = HttpApiTransport(Uri.parse('https://example.invalid'), client);
  final store = MemoryStore();
  final sessions =
      SessionController(api, store, 'fixture-install', SecureIds());
  return (
    ReviewCodeLoginCoordinator(api, sessions, SecureIds(), 'fixture-install'),
    sessions,
    store,
    requests,
  );
}

Map<String, dynamic> _error(String code) => {
      'error': {
        'code': code,
        'message': 'fictional',
        'request_id': 'fictional-request',
        'retryable': false,
        'field_errors': [],
      }
    };

void main() {
  test('a review code exchange sends only the contract fields', () async {
    final (login, sessions, _, requests) = _login(201, {
      'access_token': 'fictional-access',
      'refresh_token': 'fictional-refresh-at-least-32-characters',
      'session_id': 'fictional-session',
      'expires_in': 900,
    });

    final outcome = await login.login('  $_code  ', 'ios');

    expect(outcome, ReviewCodeOutcome.authenticated);
    expect(sessions.accessToken, 'fictional-access');
    final request = requests.single;
    expect(request.url.path, '/api/v1/auth/review-code/exchange');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    expect(body.keys.toSet(),
        {'code', 'login_attempt_id', 'installation_id', 'platform'});
    expect(body['code'], _code);
    expect(body['platform'], 'ios');
  });

  test('a pending identity keeps the review credential', () async {
    final (login, sessions, store, _) = _login(202, {
      'status': 'pending',
      'review_credential': 'fictional-review-credential',
      'expires_in': 600,
    });

    expect(
        await login.login(_code, 'android'), ReviewCodeOutcome.identityPending);
    expect(login.pendingReview?.credential, 'fictional-review-credential');
    expect(sessions.accessToken, isNull);
    expect(store.values.values.any((value) => value.contains(_code)), isFalse);
  });

  for (final entry in {
    401: ReviewCodeOutcome.wrongCode,
    404: ReviewCodeOutcome.notOffered,
    422: ReviewCodeOutcome.invalid,
    500: ReviewCodeOutcome.error,
  }.entries) {
    test('status ${entry.key} maps to ${entry.value.name}', () async {
      final (login, sessions, store, _) =
          _login(entry.key, _error('invalid_argument'));
      expect(await login.login(_code, 'ios'), entry.value);
      expect(sessions.accessToken, isNull);
      expect(store.values, isEmpty);
    });
  }

  test('blank codes are not sent', () async {
    final (login, _, _, requests) = _login(201, null);
    expect(await login.login('   ', 'ios'), ReviewCodeOutcome.invalid);
    expect(requests, isEmpty);
  });

  testWidgets('the login sheet offers a quiet 審核碼登入 entry', (tester) async {
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(),
      home: Scaffold(
        body: LoginActionButton(
          state: AuthViewState.loggedOut,
          onLogin: () {},
          onReviewCodeLogin: () => opened++,
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('review-code-login')));
    expect(opened, 1);
  });

  testWidgets('the dialog hides the code and never repeats it in errors',
      (tester) async {
    final outcomes = [
      ReviewCodeOutcome.wrongCode,
      ReviewCodeOutcome.notOffered,
      ReviewCodeOutcome.authenticated,
    ];
    final submitted = <String>[];
    ReviewCodeOutcome? closedWith;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            closedWith = await showDialog<ReviewCodeOutcome>(
              context: context,
              builder: (_) => ReviewCodeDialog(onSubmit: (code) async {
                submitted.add(code);
                return outcomes.removeAt(0);
              }),
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final submit = find.byKey(const ValueKey('review-code-submit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(
        find.byKey(const ValueKey('review-code-input')), _code);
    await tester.pump();
    final field = tester
        .widget<TextField>(find.byKey(const ValueKey('review-code-input')));
    expect(field.obscureText, isTrue);

    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('審核碼不正確，請再確認一次。'), findsOneWidget);
    // Only the obscured field holds the code; no message repeats it.
    expect(
        find.byWidgetPredicate(
            (widget) => widget is Text && (widget.data ?? '').contains(_code)),
        findsNothing);

    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('目前未開放審核碼登入。'), findsOneWidget);

    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.byType(ReviewCodeDialog), findsNothing);
    expect(closedWith, ReviewCodeOutcome.authenticated);
    expect(submitted, [_code, _code, _code]);
  });
}
