import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  test('shiftPastQuiet 正确顺延跨午夜勿扰与同日勿扰', () {
    const policy = ReminderPolicy(
      quietStart: TimeOfDayValue(22, 0),
      quietEnd: TimeOfDayValue(8, 0),
    );
    expect(policy.digestEnabled, isTrue);
    expect(policy.strongAlarmForImportant, isTrue);
    expect(
      policy.shiftPastQuiet(DateTime(2026, 12, 26, 23, 30)),
      DateTime(2026, 12, 27, 8, 0),
    );
    expect(
      policy.shiftPastQuiet(DateTime(2026, 12, 26, 2, 0)),
      DateTime(2026, 12, 26, 8, 0),
    );
    final daytime = DateTime(2026, 12, 26, 14, 0);
    expect(policy.shiftPastQuiet(daytime), daytime);

    final noonQuiet = policy.copyWith(
      quietStart: const TimeOfDayValue(13, 0),
      quietEnd: const TimeOfDayValue(14, 0),
    );
    expect(
      noonQuiet.shiftPastQuiet(DateTime(2026, 12, 26, 13, 20)),
      DateTime(2026, 12, 26, 14, 0),
    );
  });
}
