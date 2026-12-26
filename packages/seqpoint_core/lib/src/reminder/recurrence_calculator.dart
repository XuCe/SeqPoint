/// 周期规则计算与中文描述工具。
///
/// 编码格式：
/// - `'daily'`
/// - `'weekdays'`
/// - `'interval_days:<N>'`（`N >= 2`）
/// - `'weekly:<d1,d2,...>'`（1=周一..7=周日，升序去重）
/// - `'biweekly:<1..7>'`
/// - `'monthly:<1..31>'`（短月钳位至月末）
/// - `'monthly_last'`
/// - `'yearly:<M>-<D>'`（平年 2-29 钳位至 2-28）
abstract final class RecurrenceCalculator {
  static const _weekNames = ['一', '二', '三', '四', '五', '六', '日'];

  static DateTime? nextOccurrence(
    String recurrence,
    DateTime anchorLocal, {
    DateTime? afterLocal,
  }) {
    final anchor = anchorLocal.toLocal();
    final after = (afterLocal ?? anchor).toLocal();
    final h = anchor.hour, m = anchor.minute, s = anchor.second;

    if (recurrence == 'daily') {
      var next = DateTime(anchor.year, anchor.month, anchor.day + 1, h, m, s);
      while (!next.isAfter(after)) {
        next = DateTime(next.year, next.month, next.day + 1, h, m, s);
      }
      return next;
    }

    if (recurrence == 'weekdays') {
      var next = DateTime(anchor.year, anchor.month, anchor.day + 1, h, m, s);
      while (next.weekday >= DateTime.saturday || !next.isAfter(after)) {
        next = DateTime(next.year, next.month, next.day + 1, h, m, s);
      }
      return next;
    }

    if (recurrence == 'monthly_last') {
      var y = anchor.year, mo = anchor.month + 1;
      for (var i = 0; i < 1200; i++) {
        final d = DateTime(y, mo + 1, 0);
        final candidate = DateTime(d.year, d.month, d.day, h, m, s);
        if (candidate.isAfter(after)) return candidate;
        y = d.year;
        mo = d.month + 1;
      }
      return null;
    }

    if (recurrence.startsWith('interval_days:')) {
      final step = int.tryParse(recurrence.substring('interval_days:'.length));
      if (step == null || step < 1) return null;
      var next = DateTime(anchor.year, anchor.month, anchor.day + step, h, m, s);
      while (!next.isAfter(after)) {
        next = DateTime(next.year, next.month, next.day + step, h, m, s);
      }
      return next;
    }

    if (recurrence.startsWith('weekly:')) {
      final raw = recurrence.substring('weekly:'.length).split(',');
      final days = raw.map(int.tryParse).whereType<int>()
          .where((d) => d >= 1 && d <= 7).toSet().toList()..sort();
      if (days.isEmpty) return null;
      var startDay = DateTime(anchor.year, anchor.month, anchor.day + 1, h, m, s);
      // 长期逾期时按整周 O(1) 跳过，避免 366 天迭代上限导致循环事项断链。
      final afterDayUtc = DateTime.utc(after.year, after.month, after.day);
      final startDayUtc = DateTime.utc(startDay.year, startDay.month, startDay.day);
      final diffDays = afterDayUtc.difference(startDayUtc).inDays;
      if (diffDays > 14) {
        final skipWeeks = (diffDays - 7) ~/ 7;
        startDay = DateTime(startDay.year, startDay.month, startDay.day + skipWeeks * 7, h, m, s);
      }
      var next = startDay;
      for (var i = 0; i < 21; i++) {
        if (days.contains(next.weekday) && next.isAfter(after)) return next;
        next = DateTime(next.year, next.month, next.day + 1, h, m, s);
      }
      return null;
    }

    if (recurrence.startsWith('biweekly:')) {
      final weekday = int.tryParse(recurrence.substring('biweekly:'.length));
      if (weekday == null || weekday < 1 || weekday > 7) return null;
      var next = DateTime(anchor.year, anchor.month, anchor.day + 14, h, m, s);
      for (var i = 0; i < 7 && next.weekday != weekday; i++) {
        next = DateTime(next.year, next.month, next.day + 1, h, m, s);
      }
      if (!next.isAfter(after)) {
        final afterDayUtc = DateTime.utc(after.year, after.month, after.day);
        final nextDayUtc = DateTime.utc(next.year, next.month, next.day);
        final diffDays = afterDayUtc.difference(nextDayUtc).inDays;
        if (diffDays > 0) {
          final steps = diffDays ~/ 14;
          next = DateTime(next.year, next.month, next.day + steps * 14, h, m, s);
        }
        while (!next.isAfter(after)) {
          next = DateTime(next.year, next.month, next.day + 14, h, m, s);
        }
      }
      return next;
    }

    if (recurrence.startsWith('monthly:')) {
      final targetDay = int.tryParse(recurrence.substring('monthly:'.length));
      if (targetDay == null || targetDay < 1 || targetDay > 31) return null;
      var y = anchor.year, mo = anchor.month + 1;
      for (var i = 0; i < 1200; i++) {
        final last = DateTime(y, mo + 1, 0);
        final day = targetDay > last.day ? last.day : targetDay;
        final candidate = DateTime(last.year, last.month, day, h, m, s);
        if (candidate.isAfter(after)) return candidate;
        y = last.year;
        mo = last.month + 1;
      }
      return null;
    }

    if (recurrence.startsWith('yearly:')) {
      final parts = recurrence.substring('yearly:'.length).split('-');
      if (parts.length != 2) return null;
      final mo = int.tryParse(parts[0]);
      final targetDay = int.tryParse(parts[1]);
      if (mo == null || targetDay == null || mo < 1 || mo > 12 ||
          targetDay < 1 || targetDay > 31) {
        return null;
      }
      var y = anchor.year + 1;
      for (var i = 0; i < 200; i++) {
        final last = DateTime(y, mo + 1, 0).day;
        final candidate = DateTime(y, mo, targetDay > last ? last : targetDay, h, m, s);
        if (candidate.isAfter(after)) return candidate;
        y++;
      }
      return null;
    }

    return null;
  }

  /// 返回简洁中文周期描述；未知或非法编码返回空串以避免 UI 泄漏占位符。
  static String describe(String recurrence) {
    if (recurrence == 'daily') return '每天';
    if (recurrence == 'weekdays') return '每个工作日';
    if (recurrence == 'monthly_last') return '每月底';

    if (recurrence.startsWith('interval_days:')) {
      final n = int.tryParse(recurrence.substring('interval_days:'.length));
      if (n == 1) return '每天';
      if (n != null && n >= 2) return '每 $n 天';
      return '';
    }

    if (recurrence.startsWith('weekly:')) {
      final raw = recurrence.substring('weekly:'.length).split(',');
      final days = raw.map(int.tryParse).whereType<int>()
          .where((d) => d >= 1 && d <= 7).toSet().toList()..sort();
      if (days.isEmpty) return '';
      return '每周${days.map((d) => _weekNames[d - 1]).join('、')}';
    }

    if (recurrence.startsWith('biweekly:')) {
      final d = int.tryParse(recurrence.substring('biweekly:'.length));
      if (d != null && d >= 1 && d <= 7) return '每两周${_weekNames[d - 1]}';
      return '';
    }

    if (recurrence.startsWith('monthly:')) {
      final d = int.tryParse(recurrence.substring('monthly:'.length));
      if (d != null && d >= 1 && d <= 31) return '每月 $d 号';
      return '';
    }

    if (recurrence.startsWith('yearly:')) {
      final parts = recurrence.substring('yearly:'.length).split('-');
      if (parts.length == 2) {
        final mo = int.tryParse(parts[0]);
        final d = int.tryParse(parts[1]);
        if (mo != null && d != null && mo >= 1 && mo <= 12 && d >= 1 && d <= 31) {
          return '每年 $mo 月 $d 日';
        }
      }
      return '';
    }

    return '';
  }
}
