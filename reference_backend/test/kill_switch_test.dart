import 'dart:io';

import 'package:shikkit_reference_backend/src/limits/kill_switch.dart';
import 'package:test/test.dart';

void main() {
  test('is active when KILL_SWITCH is on at construction', () {
    final env = {'KILL_SWITCH': 'on'};
    final killSwitch = DefaultKillSwitch(env);

    env['KILL_SWITCH'] = 'off';

    expect(killSwitch.isActive(), isTrue);
  });

  test('is inactive when KILL_SWITCH is off', () {
    expect(DefaultKillSwitch({'KILL_SWITCH': 'off'}).isActive(), isFalse);
  });

  test('is inactive when KILL_SWITCH is unset', () {
    expect(DefaultKillSwitch({}).isActive(), isFalse);
  });

  test('KILL_SWITCH_FILE toggles on the next isActive call', () async {
    final dir = await Directory.systemTemp.createTemp('kill_switch_');
    addTearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });
    final file = File('${dir.path}/stop');
    final killSwitch = DefaultKillSwitch({'KILL_SWITCH_FILE': file.path});

    expect(killSwitch.isActive(), isFalse);

    await file.create();
    expect(killSwitch.isActive(), isTrue);

    await file.delete();
    expect(killSwitch.isActive(), isFalse);
  });
}
