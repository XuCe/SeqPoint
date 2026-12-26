import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  test('nextOccurrence 覆盖全部周期类型与闰年/月末钳位', () {
    expect(
      RecurrenceCalculator.nextOccurrence('daily', DateTime(2026, 12, 26, 9, 30)),
      DateTime(2026, 12, 27, 9, 30),
    );
    expect(
      RecurrenceCalculator.nextOccurrence('weekdays', DateTime(2026, 12, 25, 9, 0)),
      DateTime(2026, 12, 28, 9, 0), // 周五 → 下周一
    );
    expect(
      RecurrenceCalculator.nextOccurrence('interval_days:3', DateTime(2026, 12, 26, 8, 0)),
      DateTime(2026, 12, 29, 8, 0),
    );
    expect(
      RecurrenceCalculator.nextOccurrence('weekly:1,3,5', DateTime(2026, 12, 28, 9, 0)),
      DateTime(2026, 12, 30, 9, 0), // 周一 → 周三
    );
    expect(
      RecurrenceCalculator.nextOccurrence('biweekly:5', DateTime(2026, 12, 25, 17, 30)),
      DateTime(2027, 1, 8, 17, 30),
    );
    expect(
      RecurrenceCalculator.nextOccurrence('monthly:31', DateTime(2026, 1, 31, 10, 0)),
      DateTime(2026, 2, 28, 10, 0),
    );
    expect(
      RecurrenceCalculator.nextOccurrence('monthly:31', DateTime(2028, 1, 31, 10, 0)),
      DateTime(2028, 2, 29, 10, 0),
    );
    expect(
      RecurrenceCalculator.nextOccurrence('monthly_last', DateTime(2026, 2, 28, 9, 0)),
      DateTime(2026, 3, 31, 9, 0),
    );
    expect(
      RecurrenceCalculator.nextOccurrence('yearly:2-29', DateTime(2024, 2, 29, 9, 0)),
      DateTime(2025, 2, 28, 9, 0),
    );
    expect(
      RecurrenceCalculator.nextOccurrence('bad_rule', DateTime(2026, 12, 26, 9, 0)),
      isNull,
    );
  });

  test('describe 输出简洁中文文案且未知编码返回空串', () {
    expect(RecurrenceCalculator.describe('daily'), '每天');
    expect(RecurrenceCalculator.describe('weekdays'), '每个工作日');
    expect(RecurrenceCalculator.describe('weekly:1,3,5'), '每周一、三、五');
    expect(RecurrenceCalculator.describe('biweekly:5'), '每两周五');
    expect(RecurrenceCalculator.describe('monthly:15'), '每月 15 号');
    expect(RecurrenceCalculator.describe('monthly_last'), '每月底');
    expect(RecurrenceCalculator.describe('interval_days:3'), '每 3 天');
    expect(RecurrenceCalculator.describe('yearly:6-1'), '每年 6 月 1 日');
    expect(RecurrenceCalculator.describe('未开放循环'), '');
  });
}
