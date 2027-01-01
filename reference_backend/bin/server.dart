import 'dart:async';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/file_usage_store.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:shikkit_reference_backend/src/shutdown.dart';

Future<void> main() async {
  final config = BackendConfig.fromEnvironment(Platform.environment);
  final errors = config.validate();
  if (errors.isNotEmpty) {
    stderr.writeln(errors.join('\n'));
    exitCode = 1;
    return;
  }

  stdout.writeln(config.startupBanner());

  final UsageStore store = config.usageStore == 'file'
      ? FileUsageStore(config.usageStorePath!)
      : MemoryUsageStore();
  final server = await startServer(
    config,
    store: store,
    killSwitch: DefaultKillSwitch(Platform.environment),
    allowlist: ConfigAllowlist(Platform.environment),
    // One line per request says how it ended (`outcome` and, for a refusal
    // or a failure, `reason`), plus `grace: true` on a turn-grace request;
    // activity reports add `activity` lines and recorded message text adds a
    // `messages` line, with content only under the two logging settings.
    // Embedders pass their own logger to route it elsewhere.
    logger: stdout.writeln,
    address: InternetAddress.anyIPv4,
  );

  // Two stop signals close together stop the relay once, with no error.
  final shutdown = OnceShutdown(() => server.close());

  final subscriptions = <StreamSubscription<ProcessSignal>>[];
  try {
    subscriptions.add(
      ProcessSignal.sigint.watch().listen((_) => shutdown.request()),
    );
    subscriptions.add(
      ProcessSignal.sigterm.watch().listen((_) => shutdown.request()),
    );
  } on SignalException {
    // The process still serves until it is stopped another way.
  }
  await shutdown.done;
  for (final subscription in subscriptions) {
    await subscription.cancel();
  }
}
