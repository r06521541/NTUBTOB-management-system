import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'anonymous_crash.dart';
import 'basic_app.dart';
import 'foundation.dart';
import 'integration.dart';
import 'production_demo.dart';
import 'push_permission.dart';
import 'push_registration.dart';

void registerBundledFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Barlow Condensed'], text);
  });
}

Future<void> main() async {
  registerBundledFontLicenses();
  const flavor = String.fromEnvironment('APP_FLAVOR');
  const mode = String.fromEnvironment('CLIENT_MODE');
  if (flavor == 'development' && mode == 'fake') {
    final config = AppConfig.fromEnvironment();
    WidgetsFlutterBinding.ensureInitialized();
    runApp(composeRoot(config));
    return;
  }

  AnonymousCrashHooks? activeHooks;
  await (runZonedGuarded<Future<void>>(
        () async {
          // Binding initialization and runApp must remain in the same zone.
          WidgetsFlutterBinding.ensureInitialized();
          final config = await AppConfig.load();
          final store = SecureStore();
          late final AnonymousCrashQueue queue;
          try {
            final installationId =
                await ensureInstallationId(store, SecureIds());
            queue = AnonymousCrashQueue(store, installationId);
          } on Object {
            // Optional diagnostics must not prevent the existing fail-closed
            // boot UI from handling unavailable secure storage.
            runApp(BasicBootstrapApp(config: config, store: store));
            return;
          }
          final hooks = AnonymousCrashHooks(AnonymousCrashReporter(
            queue: queue,
            appFlavor: config.flavor,
            platformClass: switch (defaultTargetPlatform) {
              TargetPlatform.android => 'android',
              TargetPlatform.iOS => 'ios',
              _ => 'other',
            },
          ));
          activeHooks = hooks;
          final previousFlutter = FlutterError.onError;
          final previousPlatform = PlatformDispatcher.instance.onError;
          FlutterError.onError =
              (details) => hooks.flutter(details, previousFlutter);
          PlatformDispatcher.instance.onError = (error, stackTrace) =>
              hooks.platform(error, stackTrace, previousPlatform);
          runApp(BasicBootstrapApp(
            config: config,
            store: store,
            crashQueue: queue,
            pushMessaging: pushMessagingFor(defaultTargetPlatform),
            pushPermissionProbe: defaultTargetPlatform == TargetPlatform.iOS
                ? const MethodChannelPushPermissionProbe()
                : null,
          ));
        },
        (error, stackTrace) {
          final hooks = activeHooks;
          if (hooks == null) {
            FlutterError.presentError(
              FlutterErrorDetails(exception: error, stack: stackTrace),
            );
            return;
          }
          hooks.zone(
            error,
            stackTrace,
            (error, stackTrace) => FlutterError.presentError(
              FlutterErrorDetails(exception: error, stack: stackTrace),
            ),
          );
        },
      ) ??
      Future<void>.value());
}

/// iOS builds get push only when the build injected Firebase options.
PushMessagingPort? pushMessagingFor(
  TargetPlatform platform, {
  PushConfig? Function() config = PushConfig.fromEnvironment,
}) {
  if (platform != TargetPlatform.iOS) return null;
  final options = config();
  return options == null ? null : FirebasePushMessaging(options);
}

Widget composeRoot(AppConfig config) => config.mode == ClientMode.fake
    ? ProductionDemoApp(flavor: FlavorConfig(config.flavor))
    : BasicBootstrapApp(config: config);
