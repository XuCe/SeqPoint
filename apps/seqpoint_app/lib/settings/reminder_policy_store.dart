import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 本机提醒策略持久化（按设备生效，不进入远端同步）。
class ReminderPolicyStore {
  ReminderPolicyStore(this._prefs);

  static const storageKey = 'seqpoint.reminder.policy';

  final SharedPreferences _prefs;

  /// 全局策略变更通知器，支持多个页面与根容器同时监听而不互相覆盖。
  static final ValueNotifier<ReminderPolicy?> changes =
      ValueNotifier<ReminderPolicy?>(null);

  /// 兼容旧的单回调注册入口；新代码请监听 [changes]。
  static void Function(ReminderPolicy policy)? onSaved;

  bool get hasSavedPolicy => _prefs.containsKey(storageKey);

  static Future<ReminderPolicyStore> open() async =>
      ReminderPolicyStore(await SharedPreferences.getInstance());

  ReminderPolicy read() {
    final raw = _prefs.getString(storageKey);
    if (raw == null || raw.trim().isEmpty) return const ReminderPolicy();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const ReminderPolicy();
      TimeOfDayValue readTime(String key, TimeOfDayValue fallback) {
        final v = decoded[key];
        if (v is! String) return fallback;
        final parts = v.split(':');
        if (parts.length != 2) return fallback;
        final h = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
          return fallback;
        }
        return TimeOfDayValue(h, m);
      }

      final cap = decoded['maxSmartPerItemPerDay'];
      final lead = decoded['leadTimeMinutes'];
      return ReminderPolicy(
        workStart: readTime('workStart', const TimeOfDayValue(9, 0)),
        workEnd: readTime('workEnd', const TimeOfDayValue(19, 0)),
        quietStart: readTime('quietStart', const TimeOfDayValue(22, 0)),
        quietEnd: readTime('quietEnd', const TimeOfDayValue(8, 0)),
        digestAt: readTime('digestAt', const TimeOfDayValue(20, 0)),
        maxSmartPerItemPerDay: cap is int ? cap.clamp(1, 5) : 2,
        allowP0Breakthrough: decoded['allowP0Breakthrough'] is bool
            ? decoded['allowP0Breakthrough'] as bool
            : false,
        leadTimeBeforeDue: Duration(
          minutes: lead is int ? lead.clamp(0, 1440) : 15,
        ),
        digestEnabled: decoded['digestEnabled'] is bool
            ? decoded['digestEnabled'] as bool
            : true,
        strongAlarmForImportant: decoded['strongAlarmForImportant'] is bool
            ? decoded['strongAlarmForImportant'] as bool
            : true,
      );
    } catch (_) {
      return const ReminderPolicy();
    }
  }

  Future<void> save(ReminderPolicy policy) async {
    String fmt(TimeOfDayValue t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final payload = <String, Object?>{
      'workStart': fmt(policy.workStart),
      'workEnd': fmt(policy.workEnd),
      'quietStart': fmt(policy.quietStart),
      'quietEnd': fmt(policy.quietEnd),
      'digestAt': fmt(policy.digestAt),
      'maxSmartPerItemPerDay': policy.maxSmartPerItemPerDay.clamp(1, 5),
      'allowP0Breakthrough': policy.allowP0Breakthrough,
      'leadTimeMinutes': policy.leadTimeBeforeDue.inMinutes,
      'digestEnabled': policy.digestEnabled,
      'strongAlarmForImportant': policy.strongAlarmForImportant,
    };
    await _prefs.setString(storageKey, jsonEncode(payload));
    changes.value = policy;
    onSaved?.call(policy);
  }
}
