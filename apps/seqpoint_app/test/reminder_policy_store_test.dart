import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/settings/reminder_policy_store.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('ReminderPolicyStore 默认值、保存重载与损坏 JSON 安全回退', () async {
    final store = await ReminderPolicyStore.open();
    final initial = store.read();
    expect(initial.digestEnabled, isTrue);
    expect(initial.strongAlarmForImportant, isTrue);

    await store.save(
      initial.copyWith(
        digestEnabled: false,
        allowP0Breakthrough: true,
        strongAlarmForImportant: false,
        maxSmartPerItemPerDay: 4,
        quietStart: const TimeOfDayValue(23, 15),
        quietEnd: const TimeOfDayValue(7, 30),
        digestAt: const TimeOfDayValue(21, 0),
      ),
    );
    final reloaded = (await ReminderPolicyStore.open()).read();
    expect(reloaded.digestEnabled, isFalse);
    expect(reloaded.allowP0Breakthrough, isTrue);
    expect(reloaded.strongAlarmForImportant, isFalse);
    expect(reloaded.maxSmartPerItemPerDay, 4);
    expect(reloaded.quietStart.hour, 23);
    expect(reloaded.quietEnd.minute, 30);
    expect(reloaded.digestAt.hour, 21);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('seqpoint.reminder.policy', '{broken-json');
    final fallback = (await ReminderPolicyStore.open()).read();
    expect(fallback.digestEnabled, isTrue);
    expect(fallback.quietStart.hour, 22);
  });
}
