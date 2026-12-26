import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  const parser = TimeParser();
  final base = DateTime(2026, 12, 26, 10, 0);

  group('相对与复合时长', () {
    for (final (text, expected, matched) in [
      ('半小时后开会', DateTime(2026, 12, 26, 10, 30), '半小时后'),
      ('1个半小时后取件', DateTime(2026, 12, 26, 11, 30), '1个半小时后'),
      ('2小时15分钟后回复', DateTime(2026, 12, 26, 12, 15), '2小时15分钟后'),
      ('2天3小时后发版', DateTime(2026, 12, 28, 13, 0), '2天3小时后'),
      ('+30m喝水', DateTime(2026, 12, 26, 10, 30), '+30m'),
      ('+2h检查日志', DateTime(2026, 12, 26, 12, 0), '+2h'),
      ('+3d回访客户', DateTime(2026, 12, 29, 10, 0), '+3d'),
    ]) {
      test(text, () {
        final r = parser.parse(text, base)!;
        expect(r.dateTime, expected);
        expect(r.matchedText, matched);
        expect(r.hasExplicitClock, isTrue);
      });
    }
  });

  group('局部中文数字转写与正文保护', () {
    test('十五分钟后 / 两小时后 / 一刻 / 三刻', () {
      expect(parser.parse('十五分钟后汇报', base)!.dateTime, DateTime(2026, 12, 26, 10, 15));
      expect(parser.parse('两小时后出门', base)!.dateTime, DateTime(2026, 12, 26, 12, 0));
      expect(parser.parse('下午三点一刻开会', base)!.dateTime, DateTime(2026, 12, 26, 15, 15));
      expect(parser.parse('晚上八点三刻复盘', base)!.dateTime, DateTime(2026, 12, 26, 20, 45));
    });

    test('正文中文数字不被误消费', () {
      expect(parser.parse('买两箱牛奶', base), isNull);
      expect(parser.parse('整理十五份合同', base), isNull);
    });
  });

  group('扩展日期与非法值忽略', () {
    test('15号 / 月底 / 月末 / YYYY-MM-DD / MM-DD', () {
      expect(parser.parse('28号交材料', base)!.dateTime, DateTime(2026, 12, 28, 9));
      expect(parser.parse('15号交房租', base)!.dateTime, DateTime(2027, 1, 15, 9));
      expect(parser.parse('月底前报销', base)!.dateTime, DateTime(2026, 12, 31, 9));
      expect(parser.parse('月末盘点', DateTime(2026, 12, 31, 18, 0))!.dateTime,
          DateTime(2027, 1, 31, 9));
      expect(parser.parse('2026-12-30复核', base)!.dateTime, DateTime(2026, 12, 30, 9));
      expect(parser.parse('12-30复核', base)!.dateTime, DateTime(2026, 12, 30, 9));
    });

    test('非法号数忽略但不吞掉有效时刻', () {
      final r = parser.parse('8:59 0号会议室', DateTime(2026, 9, 5, 10))!;
      expect(r.dateTime, DateTime(2026, 9, 6, 8, 59));
      expect(r.matchedText, '8:59');
      expect(parser.parse('32号开会', base), isNull);
    });
  });

  group('时间段表达式取起始时刻且完整覆盖matchedText', () {
    for (final (text, expected, matched) in [
      ('10-12点开会', DateTime(2026, 12, 27, 10, 0), '10-12点'),
      ('明天9:00-11:00评审', DateTime(2026, 12, 27, 9, 0), '明天9:00-11:00'),
      ('下午2点到4点培训', DateTime(2026, 12, 26, 14, 0), '下午2点到4点'),
      ('明天14:00~16:00面试', DateTime(2026, 12, 27, 14, 0), '明天14:00~16:00'),
    ]) {
      test(text, () {
        final r = parser.parse(text, base)!;
        expect(r.dateTime, expected);
        expect(r.matchedText, matched);
        expect(r.hasExplicitClock, isTrue);
      });
    }
  });

  group('周期扩展与尾随时刻合并', () {
    test('工作日 / 两周 / 月底 / 每隔N天 / 每年 / 多星期', () {
      final work = parser.parse('每个工作日早上9点站会', DateTime(2026, 12, 26, 10))!;
      expect(work.recurrence, 'weekdays');
      expect(work.dateTime, DateTime(2026, 12, 28, 9, 0));
      expect(work.hasExplicitClock, isTrue);

      final biweekly = parser.parse('每两周周五下午5点半发版', DateTime(2026, 12, 26, 10))!;
      expect(biweekly.recurrence, 'biweekly:5');
      expect(biweekly.dateTime.hour, 17);
      expect(biweekly.dateTime.minute, 30);

      expect(parser.parse('每月底对账', base)!.recurrence, 'monthly_last');
      expect(parser.parse('每隔3天浇花', base)!.recurrence, 'interval_days:3');
      expect(parser.parse('每隔1天打卡', base)!.recurrence, 'daily');
      expect(parser.parse('每年6月1日儿童节', base)!.recurrence, 'yearly:6-1');
      expect(parser.parse('每周一三五健身', base)!.recurrence, 'weekly:1,3,5');
      expect(
        parser.parse('每月底晚上8点总结', DateTime(2026, 12, 31, 10))!.dateTime,
        DateTime(2026, 12, 31, 20),
      );
      expect(parser.parse('下个工作日回复', base)?.recurrence, isNull);
      expect(parser.parse('2月30日开会', base), isNull);
      expect(parser.parse('0天0小时后检查', base), isNull);
      expect(parser.parse('版本110-12点更新', base), isNull);
    });
  });
}
