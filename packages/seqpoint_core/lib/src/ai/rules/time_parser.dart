/// 时间解析结果。
class ParsedTime {
  const ParsedTime({
    required this.dateTime,
    required this.matchedText,
    this.hasExplicitClock = false,
    this.recurrence,
  });

  /// 解析出的绝对时刻。只有日期时，时刻为当天默认时刻（09:00）。
  final DateTime dateTime;

  /// 命中的原文片段，供调用方从标题中剥离。
  final String matchedText;

  /// 是否含具体时刻。false 表示只有日期——提醒策略据此区分：
  /// 有时刻的提前 15 分钟提醒，只有日期的当天 09:00 提醒。
  final bool hasExplicitClock;

  /// 周期表达：'daily' | 'weekdays' | 'interval_days:N' | 'weekly:d1,...' |
  /// 'biweekly:d' | 'monthly:N' | 'monthly_last' | 'yearly:M-D'。
  final String? recurrence;

  bool get isRecurring => recurrence != null;
}

/// 中文相对时间解析。纯本地规则，不调用模型。
///
/// 覆盖：相对/复合时长、时间段、扩展日期（N号/月底/YYYY-MM-DD/MM-DD）、
/// 周期扩展（工作日/每两周/每月底/每隔N天/每年/多星期）及既有中文时刻表达。
class TimeParser {
  const TimeParser();

  /// 只有日期时的默认时刻，与提醒策略中"只有日期 → 当天 09:00"一致。
  static const defaultHour = 9;

  ParsedTime? parse(String text, DateTime now) {
    // 1) 周期表达优先（可合并尾随具体时刻）。
    final recurring = _parseRecurrence(text, now);
    if (recurring != null) return recurring;

    // 2) 相对时长 / 复合时长（含 +30m / +2h / +3d）。
    final relative = _parseRelativeDuration(text, now);
    if (relative != null) return relative;

    // 3) "今晚""明早"这类日期与时段合一的词。
    if (_dayPeriod.hasMatch(text)) return _parseDayPeriod(text, now);

    // 4) 常规日期 + 时刻 / 时间段。
    final date = _parseDate(text, now);
    if (date == null && _weekRange.hasMatch(text)) return null;
    final dateStart = date == null ? 0 : text.indexOf(date.matched);
    final beforeDate = date == null ? '' : text.substring(0, dateStart);
    final afterDate = date == null
        ? text
        : text.substring(dateStart + date.matched.length);
    final clock = _parseClock(afterDate, hasDate: date != null) ??
        (date == null ? null : _parseClock(beforeDate, hasDate: true));
    if (clock == null &&
        [afterDate, beforeDate].any((part) =>
            _clockWithMinute.hasMatch(part) || _clockHourOnly.hasMatch(part))) {
      return null;
    }

    if (date == null && clock == null) return null;

    // 只有时刻没有日期：今天该时刻；若已过则顺延到明天。
    if (date == null) {
      final today =
          DateTime(now.year, now.month, now.day, clock!.hour, clock.minute);
      final target = today.isAfter(now)
          ? today
          : DateTime(now.year, now.month, now.day + 1, clock.hour, clock.minute);
      return ParsedTime(
        dateTime: target,
        matchedText: clock.matched,
        hasExplicitClock: true,
      );
    }

    // 只有日期：用默认时刻。
    if (clock == null) {
      return ParsedTime(
        dateTime:
            DateTime(date.date.year, date.date.month, date.date.day, defaultHour),
        matchedText: date.matched,
        hasExplicitClock: false,
      );
    }

    final matched = afterDate.contains(clock.matched)
        ? '${date.matched}${clock.matched}'
        : '${clock.matched}${date.matched}';
    return ParsedTime(
      dateTime: DateTime(date.date.year, date.date.month, date.date.day,
          clock.hour, clock.minute),
      matchedText: matched,
      hasExplicitClock: true,
    );
  }

  // ---- 相对与复合时长 ----

  static final _compoundDayHour = RegExp(
      r'([0-9]{1,3}|[一二两三四五六七八九十]{1,3})\s*天\s*([0-9]{1,2}|[一二两三四五六七八九十]{1,3})\s*(?:个)?小时(?:之)?后');
  static final _compoundHourMin = RegExp(
      r'([0-9]{1,2}|[一二两三四五六七八九十]{1,3})\s*(?:个)?小时\s*([0-9]{1,2}|[一二两三四五六七八九十]{1,3})\s*分(?:钟)?(?:之)?后');
  static final _hourAndHalf =
      RegExp(r'([0-9]{1,2}|[一二两三四五六七八九十]{1,2})\s*个半小时(?:之)?后');
  static final _halfHour = RegExp(r'半(?:个)?小时(?:之)?后');
  static final _hoursLater =
      RegExp(r'([0-9]{1,3}|[一二两三四五六七八九十]{1,3})\s*(?:个)?小时(?:之)?后');
  static final _minutesLater =
      RegExp(r'([0-9]{1,3}|[一二两三四五六七八九十]{1,3})\s*分(?:钟)?(?:之)?后');
  static final _shortOffset =
      RegExp(r'(?<![A-Za-z0-9])\+(\d{1,3})([dhm])(?![A-Za-z0-9])');

  ParsedTime? _parseRelativeDuration(String text, DateTime now) {
    final cdh = _compoundDayHour.firstMatch(text);
    if (cdh != null) {
      final days = _cnOrInt(cdh.group(1)!);
      final hours = _cnOrInt(cdh.group(2)!);
      if (days != null && hours != null && (days > 0 || hours > 0)) {
        return ParsedTime(
          dateTime: now.add(Duration(days: days, hours: hours)),
          matchedText: cdh.group(0)!,
          hasExplicitClock: true,
        );
      }
    }

    final chm = _compoundHourMin.firstMatch(text);
    if (chm != null) {
      final hours = _cnOrInt(chm.group(1)!);
      final mins = _cnOrInt(chm.group(2)!);
      if (hours != null && mins != null && (hours > 0 || mins > 0)) {
        return ParsedTime(
          dateTime: now.add(Duration(hours: hours, minutes: mins)),
          matchedText: chm.group(0)!,
          hasExplicitClock: true,
        );
      }
    }

    final hh = _hourAndHalf.firstMatch(text);
    if (hh != null) {
      final hours = _cnOrInt(hh.group(1)!);
      if (hours != null && hours >= 0) {
        return ParsedTime(
          dateTime: now.add(Duration(minutes: hours * 60 + 30)),
          matchedText: hh.group(0)!,
          hasExplicitClock: true,
        );
      }
    }

    final half = _halfHour.firstMatch(text);
    if (half != null) {
      return ParsedTime(
        dateTime: now.add(const Duration(minutes: 30)),
        matchedText: half.group(0)!,
        hasExplicitClock: true,
      );
    }

    final hm = _hoursLater.firstMatch(text);
    if (hm != null) {
      final hours = _cnOrInt(hm.group(1)!);
      if (hours != null && hours > 0) {
        return ParsedTime(
          dateTime: now.add(Duration(hours: hours)),
          matchedText: hm.group(0)!,
          hasExplicitClock: true,
        );
      }
    }

    final mm = _minutesLater.firstMatch(text);
    if (mm != null) {
      final mins = _cnOrInt(mm.group(1)!);
      if (mins != null && mins > 0) {
        return ParsedTime(
          dateTime: now.add(Duration(minutes: mins)),
          matchedText: mm.group(0)!,
          hasExplicitClock: true,
        );
      }
    }

    final sm = _shortOffset.firstMatch(text);
    if (sm != null) {
      final value = int.parse(sm.group(1)!);
      if (value > 0) {
        final duration = switch (sm.group(2)!) {
          'd' => Duration(days: value),
          'h' => Duration(hours: value),
          _ => Duration(minutes: value),
        };
        return ParsedTime(
          dateTime: now.add(duration),
          matchedText: sm.group(0)!,
          hasExplicitClock: true,
        );
      }
    }

    return null;
  }

  // ---- 周期 ----

  static final _everyWorkday = RegExp(r'每(?:个)?工作日');
  static final _everyBiweekly =
      RegExp(r'(?:每两周|隔周)(?:的)?(?:周|星期|礼拜)?([一二三四五六日天1-7])');
  static final _everyWeekday =
      RegExp(r'每(?:个)?(?:周|星期|礼拜)([一二三四五六日天1-7]{1,7})');
  static final _everyMonthLast = RegExp(r'每(?:个)?(?:月底|月末|月最后一天)');
  static final _everyMonthDay = RegExp(r'每(?:个)?月(\d{1,2})[号日]');
  static final _everyNDays =
      RegExp(r'每(?:隔)?\s*([0-9]{1,3}|[一二两三四五六七八九十]{1,3})\s*天');
  static final _everyYearly = RegExp(r'每年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*[号日]');
  static final _everyDay = RegExp(r'每天|每日');

  ParsedTime? _parseRecurrence(String text, DateTime now) {
    ParsedTime withOptionalClock(
      DateTime baseDate,
      RegExpMatch m,
      String recurrence,
    ) {
      final tail = text.substring(m.end);
      final clock = _parseClock(tail, hasDate: true);
      if (clock != null) {
        return ParsedTime(
          dateTime: DateTime(baseDate.year, baseDate.month, baseDate.day,
              clock.hour, clock.minute),
          matchedText: '${m.group(0)!}${clock.matched}',
          hasExplicitClock: true,
          recurrence: recurrence,
        );
      }
      return ParsedTime(
        dateTime: _atDefaultHour(baseDate),
        matchedText: m.group(0)!,
        recurrence: recurrence,
      );
    }

    final workm = _everyWorkday.firstMatch(text);
    if (workm != null) {
      var target = DateTime(now.year, now.month, now.day);
      final tailClock = _parseClock(text.substring(workm.end), hasDate: true);
      final candidateHour = tailClock?.hour ?? defaultHour;
      final candidateMinute = tailClock?.minute ?? 0;
      if (target.weekday >= DateTime.saturday ||
          !DateTime(target.year, target.month, target.day, candidateHour,
                  candidateMinute)
              .isAfter(now)) {
        target = target.add(const Duration(days: 1));
      }
      while (target.weekday >= DateTime.saturday) {
        target = target.add(const Duration(days: 1));
      }
      return withOptionalClock(target, workm, 'weekdays');
    }

    bool isPastWithTail(DateTime baseDate, RegExpMatch m) {
      final clock = _parseClock(text.substring(m.end), hasDate: true);
      final dt = DateTime(
        baseDate.year,
        baseDate.month,
        baseDate.day,
        clock?.hour ?? defaultHour,
        clock?.minute ?? 0,
      );
      return !dt.isAfter(now);
    }

    final bm = _everyBiweekly.firstMatch(text);
    if (bm != null) {
      final weekday = _weekdayValue(bm.group(1)!);
      if (weekday != null) {
        var next = _nextWeekday(now, weekday, allowToday: true);
        if (isPastWithTail(next, bm)) {
          next = next.add(const Duration(days: 14));
        }
        return withOptionalClock(next, bm, 'biweekly:$weekday');
      }
    }

    final wm = _everyWeekday.firstMatch(text);
    if (wm != null) {
      final rawDays = wm.group(1)!;
      final days = <int>{};
      for (final ch in rawDays.split('')) {
        final d = _weekdayValue(ch);
        if (d != null) days.add(d);
      }
      if (days.isNotEmpty) {
        final sorted = days.toList()..sort();
        final candidates = <DateTime>[];
        for (final d in sorted) {
          var next = _nextWeekday(now, d, allowToday: true);
          if (isPastWithTail(next, wm)) {
            next = next.add(const Duration(days: 7));
          }
          candidates.add(next);
        }
        final next = candidates.reduce((a, b) => a.isBefore(b) ? a : b);
        return withOptionalClock(next, wm, 'weekly:${sorted.join(',')}');
      }
    }

    final mlm = _everyMonthLast.firstMatch(text);
    if (mlm != null) {
      var target = _lastDayOfMonth(now.year, now.month);
      if (isPastWithTail(target, mlm)) {
        target = _lastDayOfMonth(now.year, now.month + 1);
      }
      return withOptionalClock(target, mlm, 'monthly_last');
    }

    final mm = _everyMonthDay.firstMatch(text);
    if (mm != null) {
      final day = int.parse(mm.group(1)!);
      if (day >= 1 && day <= 31) {
        var target = _clampedDate(now.year, now.month, day);
        if (isPastWithTail(target, mm)) {
          target = _clampedDate(now.year, now.month + 1, day);
        }
        return withOptionalClock(target, mm, 'monthly:$day');
      }
    }

    final ym = _everyYearly.firstMatch(text);
    if (ym != null) {
      final month = int.parse(ym.group(1)!);
      final day = int.parse(ym.group(2)!);
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        var target = _clampedDate(now.year, month, day);
        if (isPastWithTail(target, ym)) {
          target = _clampedDate(now.year + 1, month, day);
        }
        return withOptionalClock(target, ym, 'yearly:$month-$day');
      }
    }

    final nm = _everyNDays.firstMatch(text);
    if (nm != null) {
      final n = _cnOrInt(nm.group(1)!);
      if (n != null && n >= 1) {
        final code = n == 1 ? 'daily' : 'interval_days:$n';
        return withOptionalClock(
          DateTime(now.year, now.month, now.day + n),
          nm,
          code,
        );
      }
    }

    final dm = _everyDay.firstMatch(text);
    if (dm != null) {
      // 仅当显式指定了今日晚于现在的时刻（如上午输入「每天下午3点」）时才落在今天；
      // 纯「每天」无时刻保持既有回归契约顺延至次日。
      final today = DateTime(now.year, now.month, now.day);
      final tailClock = _parseClock(text.substring(dm.end), hasDate: true);
      final target = tailClock != null && !isPastWithTail(today, dm)
          ? today
          : DateTime(now.year, now.month, now.day + 1);
      return withOptionalClock(target, dm, 'daily');
    }

    return null;
  }

  // ---- 日期 ----

  static final _isoDate =
      RegExp(r'(?<!\d)(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?!\d)');
  static final _monthDashDay = RegExp(
    r'(?<![\d-])(\d{1,2})-(\d{1,2})(?![\d:-]|\s*(?:点|页|章|节|度|倍|人|元|层|号|版))',
  );
  static final _absoluteDate = RegExp(r'(\d{1,2})\s*月\s*(\d{1,2})\s*[号日]');
  static final _monthEnd = RegExp(r'(?:月底|月末)');
  static final _dayOfMonth = RegExp(
    r'(?<![\d月])(\d{1,2})\s*[号日](?!楼|栋|线|厅|仓库|窗口|门|电池|路|房|床|桌|车)',
  );
  static final _relativeDay = RegExp(
    r'(?<!目|以|之|之前|然)(前天|昨天|今天|今日|明天|明日|后天|大后天)(?!气|天)',
  );
  static final _daysLater = RegExp(r'(\d{1,3})\s*天(?:之)?后');
  static final _weekRef = RegExp(
      r'(这|本|下|下下|上)?(?:个)?(?:周|星期|礼拜)([一二三四五六日天]|[1-7](?![\d:：点]))');
  static final _weekRange = RegExp(r'(?:这|本|下下|下|上)(?:个)?(?:周|星期|礼拜)');

  _DateMatch? _parseDate(String text, DateTime now) {
    final im = _isoDate.firstMatch(text);
    if (im != null) {
      final year = int.parse(im.group(1)!);
      final month = int.parse(im.group(2)!);
      final day = int.parse(im.group(3)!);
      if (_isValidDate(year, month, day)) {
        return _DateMatch(DateTime(year, month, day), im.group(0)!);
      }
    }

    final am = _absoluteDate.firstMatch(text);
    if (am != null) {
      final month = int.parse(am.group(1)!);
      final day = int.parse(am.group(2)!);
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31 &&
          _isValidDate(now.year, month, day)) {
        var target = DateTime(now.year, month, day);
        if (target.isBefore(DateTime(now.year, now.month, now.day))) {
          final nextYear = now.year + 1;
          if (_isValidDate(nextYear, month, day)) {
            target = DateTime(nextYear, month, day);
          }
        }
        return _DateMatch(target, am.group(0)!);
      }
      // 显式写出的非法「X月Y日」（如平年 2月29日、4月31日）不得跌落为本月/下月「Y日」。
      return null;
    }

    final mdm = _monthDashDay.firstMatch(text);
    if (mdm != null) {
      final month = int.parse(mdm.group(1)!);
      final day = int.parse(mdm.group(2)!);
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31 &&
          _isValidDate(now.year, month, day)) {
        var target = DateTime(now.year, month, day);
        if (target.isBefore(DateTime(now.year, now.month, now.day))) {
          final nextYear = now.year + 1;
          if (_isValidDate(nextYear, month, day)) {
            target = DateTime(nextYear, month, day);
          }
        }
        return _DateMatch(target, mdm.group(0)!);
      }
    }

    final rm = _relativeDay.firstMatch(text);
    if (rm != null) {
      final offset = switch (rm.group(1)!) {
        '前天' => -2,
        '昨天' => -1,
        '今天' || '今日' => 0,
        '明天' || '明日' => 1,
        '后天' => 2,
        '大后天' => 3,
        _ => 0,
      };
      final base = DateTime(now.year, now.month, now.day);
      return _DateMatch(
          DateTime(base.year, base.month, base.day + offset), rm.group(0)!);
    }

    final dm = _daysLater.firstMatch(text);
    if (dm != null) {
      final days = int.parse(dm.group(1)!);
      final base = DateTime(now.year, now.month, now.day);
      return _DateMatch(
          DateTime(base.year, base.month, base.day + days), dm.group(0)!);
    }

    final mem = _monthEnd.firstMatch(text);
    if (mem != null) {
      var target = _lastDayOfMonth(now.year, now.month);
      final today = DateTime(now.year, now.month, now.day);
      final tailClock = _parseClock(text.substring(mem.end), hasDate: true);
      final candidate = DateTime(target.year, target.month, target.day,
          tailClock?.hour ?? defaultHour, tailClock?.minute ?? 0);
      if (target.isBefore(today) || (target == today && !candidate.isAfter(now))) {
        target = _lastDayOfMonth(now.year, now.month + 1);
      }
      return _DateMatch(target, mem.group(0)!);
    }

    final wm = _weekRef.firstMatch(text);
    if (wm != null) {
      final weekday = _weekdayValue(wm.group(2)!);
      if (weekday != null) {
        final prefix = wm.group(1);
        final target = switch (prefix) {
          '下' => _nextWeekday(now, weekday, allowToday: false, weekOffset: 1),
          '下下' => _nextWeekday(now, weekday, allowToday: false, weekOffset: 2),
          '上' => _nextWeekday(now, weekday, allowToday: false, weekOffset: -1),
          _ => _nextWeekday(now, weekday, allowToday: true),
        };
        return _DateMatch(target, wm.group(0)!);
      }
    }

    // N号/N日：仅接受 1..31，跳过 0号/32号 等非法编号不阻塞其他时刻解析。
    for (final dom in _dayOfMonth.allMatches(text)) {
      final day = int.parse(dom.group(1)!);
      if (day < 1 || day > 31) continue;
      var target = _clampedDate(now.year, now.month, day);
      final today = DateTime(now.year, now.month, now.day);
      final tailClock = _parseClock(text.substring(dom.end), hasDate: true) ??
          _parseClock(text.substring(0, dom.start), hasDate: true);
      final candidate = DateTime(target.year, target.month, target.day,
          tailClock?.hour ?? defaultHour, tailClock?.minute ?? 0);
      if (target.isBefore(today) || (target == today && !candidate.isAfter(now))) {
        target = _clampedDate(now.year, now.month + 1, day);
      }
      return _DateMatch(target, dom.group(0)!);
    }

    return null;
  }

  /// "今晚""明早"这类日期与时段合一的词，避开「今后晚」「然后上」「说明早」等连词误伤。
  static final _dayPeriod =
      RegExp(r'(?<!以|今|然|之|说)(今|明|后)(晚上|晚|早上|早|上午|下午|中午)(?!点)');

  ParsedTime? _parseDayPeriod(String text, DateTime now) {
    final m = _dayPeriod.firstMatch(text);
    if (m == null) return null;

    final dayOffset = switch (m.group(1)!) {
      '今' => 0,
      '明' => 1,
      '后' => 2,
      _ => 0,
    };
    final hour = switch (m.group(2)!) {
      '早上' || '早' => 8,
      '上午' => 9,
      '中午' => 12,
      '下午' => 15,
      '晚上' || '晚' => 20,
      _ => defaultHour,
    };

    final base = DateTime(now.year, now.month, now.day);
    final day = DateTime(base.year, base.month, base.day + dayOffset);

    final tail = text.substring(m.end);
    final clock = _parseClock(tail, inheritedPeriod: m.group(2));
    if (clock == null &&
        (_clockWithMinute.hasMatch(tail) || _clockHourOnly.hasMatch(tail))) {
      return null;
    }
    if (clock != null) {
      if ((m.group(2) == '晚' || m.group(2) == '晚上') &&
          clock.matched.trimLeft().startsWith('凌晨')) {
        return null;
      }
      return ParsedTime(
        dateTime:
            DateTime(day.year, day.month, day.day, clock.hour, clock.minute),
        matchedText: '${m.group(0)!}${clock.matched}',
        hasExplicitClock: true,
      );
    }

    return ParsedTime(
      dateTime: DateTime(day.year, day.month, day.day, hour),
      matchedText: m.group(0)!,
      hasExplicitClock: true,
    );
  }

  // ---- 时刻与时间段 ----

  static final _clockRange = RegExp(
    r'(上午|下午|晚上|晚|中午|早上|凌晨)?\s*'
    r'(?:(\d{1,2})\s*[:：]\s*(\d{2})\s*[-~～到至]\s*\d{1,2}\s*[:：]\s*\d{2}'
    r'|([0-9]{1,2}|[零一二两三四五六七八九十]{1,3})\s*点?\s*[-~～到至]\s*'
    r'(?:[0-9]{1,2}|[零一二两三四五六七八九十]{1,3})\s*点(?:\s*(?:半|一刻|三刻|[0-9]{1,2}\s*分))?)',
  );
  static final _clockWithMinute =
      RegExp(r'(上午|下午|晚上|晚|中午|早上|凌晨)?\s*(\d{1,2})\s*[:：]\s*(\d{2})');
  static final _clockHourOnly = RegExp(
      r'(上午|下午|晚上|晚|中午|早上|凌晨)?\s*([0-9]{1,2}|[零一二两三四五六七八九十]{1,3})\s*点(?:\s*(半|一刻|三刻|[0-9]{1,2}\s*分))?');
  static final _periodOnly = RegExp(r'(上午|下午|晚上|中午|早上|凌晨|^晚(?=\s*$))');
  static final _numberCharacter = RegExp(r'[0-9零一二两三四五六七八九十百千万亿]');
  static final _trailingMinutes = RegExp(r'^\s*[0-9]+\s*分');

  _ClockMatch? _parseClock(String text,
      {String? inheritedPeriod, bool hasDate = false}) {
    final rm = _clockRange.firstMatch(text);
    if (rm != null) {
      final token = rm.group(2) ?? rm.group(4);
      final start = token == null ? rm.start : rm.start + rm.group(0)!.indexOf(token);
      final hasLeftDigit =
          start > 0 && _numberCharacter.hasMatch(text[start - 1]);
      if (hasLeftDigit) {
        return null;
      }
      final period = rm.group(1) ?? inheritedPeriod;
      if (rm.group(2) != null && rm.group(3) != null) {
        final hour = int.parse(rm.group(2)!);
        final minute = int.parse(rm.group(3)!);
        if (hour <= 23 && minute <= 59) {
          return _ClockMatch(_applyPeriod(hour, period), minute, rm.group(0)!);
        }
      } else if (rm.group(4) != null) {
        final hour = _hourValue(rm.group(4)!);
        if (hour != null && hour <= 23) {
          return _ClockMatch(_applyPeriod(hour, period), 0, rm.group(0)!);
        }
      }
    }

    final wm = _clockWithMinute.firstMatch(text);
    if (wm != null) {
      final start = wm.start + wm.group(0)!.indexOf(wm.group(2)!);
      if ((start > 0 && _numberCharacter.hasMatch(text[start - 1])) ||
          (wm.end < text.length && _numberCharacter.hasMatch(text[wm.end]))) {
        return null;
      }
      final period = wm.group(1) ?? inheritedPeriod;
      var hour = int.parse(wm.group(2)!);
      final minute = int.parse(wm.group(3)!);
      if (hour <= 23 && minute <= 59) {
        if ((period == '晚' || period == '晚上') && hour >= 1 && hour <= 5) {
          return null;
        }
        hour = _applyPeriod(hour, period);
        return _ClockMatch(hour, minute, wm.group(0)!);
      }
      return null;
    }

    final hm = _clockHourOnly.firstMatch(text);
    if (hm != null) {
      final start = hm.start + hm.group(0)!.indexOf(hm.group(2)!);
      final tail = text.substring(hm.end);
      if ((start > 0 && _numberCharacter.hasMatch(text[start - 1])) ||
          (hm.group(3) == null &&
              ((tail.isNotEmpty && _numberCharacter.hasMatch(tail[0])) ||
                  _trailingMinutes.hasMatch(tail)))) {
        return null;
      }
      final period = hm.group(1) ?? inheritedPeriod;
      final hour = _hourValue(hm.group(2)!);
      if (hour != null && hour <= 23) {
        if ((period == '晚' || period == '晚上') && hour >= 1 && hour <= 5) {
          return null;
        }
        var minute = 0;
        final minutePart = hm.group(3);
        if (minutePart != null) {
          if (minutePart.contains('半')) {
            minute = 30;
          } else if (minutePart.contains('三刻')) {
            minute = 45;
          } else if (minutePart.contains('一刻')) {
            minute = 15;
          } else {
            minute =
                int.tryParse(minutePart.replaceAll(RegExp(r'[^\d]'), '')) ?? 0;
          }
        }
        if (minute <= 59) {
          return _ClockMatch(_applyPeriod(hour, period), minute, hm.group(0)!);
        }
      }
      return null;
    }

    final pm = _periodOnly.firstMatch(text);
    if (pm != null) {
      if (pm.group(1) == '晚' && !hasDate) return null;
      final hour = switch (pm.group(1)!) {
        '凌晨' => 6,
        '早上' || '上午' => 9,
        '中午' => 12,
        '下午' => 15,
        '晚上' || '晚' => 20,
        _ => defaultHour,
      };
      return _ClockMatch(hour, 0, pm.group(0)!);
    }

    return null;
  }

  /// 把 12 小时制的说法折算为 24 小时制。
  static int _applyPeriod(int hour, String? period) {
    if (period == null) return hour;
    return switch (period) {
      '下午' => hour < 12 ? hour + 12 : hour,
      '晚上' || '晚' =>
        hour == 0 || hour == 12 ? 24 : (hour < 12 ? hour + 12 : hour),
      '中午' => hour == 12 ? 12 : (hour < 12 ? hour + 12 : hour),
      '凌晨' => hour == 12 ? 0 : hour,
      '早上' || '早' || '上午' => hour,
      _ => hour,
    };
  }

  // ---- 工具 ----

  static const _cnDigits = {
    '零': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
    '十': 10,
  };

  /// 支持阿拉伯数字与常用两位数中文数字（如 "十五"、"二十五"）。
  static int? _cnOrInt(String raw) {
    final direct = int.tryParse(raw);
    if (direct != null) return direct;
    if (raw == '十') return 10;
    if (raw.length == 1) return _cnDigits[raw];
    if (raw.startsWith('十') && raw.length == 2) {
      final unit = _cnDigits[raw[1]];
      return unit == null || unit < 1 || unit > 9 ? null : 10 + unit;
    }
    if (raw.endsWith('十') && raw.length == 2) {
      final tens = _cnDigits[raw[0]];
      return tens == null || tens < 2 || tens > 9 ? null : tens * 10;
    }
    if (raw.length == 3 && raw[1] == '十') {
      final tens = _cnDigits[raw[0]];
      final unit = _cnDigits[raw[2]];
      if (tens == null || unit == null || tens < 2 || unit < 1 || unit > 9) {
        return null;
      }
      return tens * 10 + unit;
    }
    return null;
  }

  /// 支持 "3"、"三"、"十"、"十一"、"二十一" 等写法。
  static int? _hourValue(String raw) {
    final direct = int.tryParse(raw);
    if (direct != null) return direct;
    if (raw == '十') return 10;
    if (raw == '二十') return 20;
    if (raw.startsWith('二十') && raw.length == 3) {
      final unit = _cnDigits[raw[2]];
      return unit == null || unit < 1 || unit > 9 ? null : 20 + unit;
    }
    if (raw.startsWith('十') && raw.length == 2) {
      final unit = _cnDigits[raw[1]];
      return unit == null || unit < 1 || unit > 9 ? null : 10 + unit;
    }
    if (raw.length == 1) return _cnDigits[raw];
    return null;
  }

  /// 周一=1 … 周日=7，与 DateTime.weekday 一致。
  static int? _weekdayValue(String raw) {
    if (raw == '日' || raw == '天' || raw == '7') return 7;
    final n = int.tryParse(raw);
    if (n != null && n >= 1 && n <= 7) return n;
    return _cnDigits[raw];
  }

  static DateTime _lastDayOfMonth(int year, int month) =>
      DateTime(year, month + 1, 0);

  static DateTime _clampedDate(int year, int month, int day) {
    final last = _lastDayOfMonth(year, month).day;
    final normalized = DateTime(year, month, 1);
    return DateTime(normalized.year, normalized.month, day > last ? last : day);
  }

  static bool _isValidDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return false;
    final d = DateTime(year, month, day);
    return d.year == year && d.month == month && d.day == day;
  }

  static DateTime _nextWeekday(
    DateTime now,
    int weekday, {
    required bool allowToday,
    int weekOffset = 0,
  }) {
    final base = DateTime(now.year, now.month, now.day);
    var delta = weekday - base.weekday;
    if (weekOffset == 0 && (delta < 0 || (delta == 0 && !allowToday))) {
      delta += 7;
    }
    return DateTime(base.year, base.month, base.day + delta + weekOffset * 7);
  }

  static DateTime _atDefaultHour(DateTime d) =>
      DateTime(d.year, d.month, d.day, defaultHour);
}

class _DateMatch {
  const _DateMatch(this.date, this.matched);
  final DateTime date;
  final String matched;
}

class _ClockMatch {
  const _ClockMatch(this.hour, this.minute, this.matched);
  final int hour;
  final int minute;
  final String matched;
}
