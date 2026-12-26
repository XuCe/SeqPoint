import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';

import '../platform/android_alarm_bridge.dart';

typedef PlannedReminder = ({
  Item item,
  DateTime fireAt,
  bool isStrong,
  bool isDigest,
  String? customTitle,
  String? customBody,
});

/// 相同事项与时刻只生成一条计划；平台状态独立持久化。
Map<String, PlannedReminder> reminderPlans(
  SeqDatabase db,
  DateTime now, {
  bool includePast = false,
  ReminderPolicy? policy,
}) {
  final effectivePolicy = policy ?? const ReminderPolicy(digestEnabled: false);
  final result = <String, PlannedReminder>{};

  bool shouldUseStrongAlarm(Item item, bool reminderStrong) {
    if (item.alarmOverride == AlarmOverride.on) return true;
    if (item.alarmOverride == AlarmOverride.off) return false;
    return reminderStrong ||
        (item.isImportant && effectivePolicy.strongAlarmForImportant);
  }

  DateTime applyQuietShift(Item item, DateTime time, bool isStrong) {
    if (isStrong) return time;
    if (item.priority == Priority.p0 && effectivePolicy.allowP0Breakthrough) {
      return time;
    }
    if (policy == null) return time;
    return effectivePolicy.shiftPastQuiet(time);
  }

  void add(Item item, DateTime? time, {required bool isStrong}) {
    if (time == null) return;
    final shifted = applyQuietShift(item, time, isStrong);
    if (!includePast && !shifted.isAfter(now)) return;
    final at = shifted.toUtc();
    result['${item.id}|${at.toIso8601String()}'] = (
      item: item,
      fireAt: at,
      isStrong: isStrong,
      isDigest: false,
      customTitle: null,
      customBody: null,
    );
  }

  final reminders = ReminderRepository(db).enabledForOpenItems();
  final reminderRepo = ReminderRepository(db);
  final remindableItems = ItemRepository(db).remindable(
    withTriggerOnly: true,
    now: now,
  );
  for (final item in remindableItems) {
    final records = reminders[item.id] ?? const <Reminder>[];
    final allItemRecords = reminderRepo.forItem(item.id);
    // 仅当显式存在 offsetMinutes == 0 且 enabled == false 的记录时才抑制准时提醒，
    // 兼容旧版仅存 relative(-15m) 的数据继续在 dueAt 触发。
    final dueAtSuppressed = allItemRecords.any(
      (r) =>
          r.mode == ReminderMode.relative &&
          r.offsetMinutes == 0 &&
          !r.enabled,
    );
    final snoozes = records
        .where((r) =>
            r.enabled &&
            r.mode == ReminderMode.exact &&
            r.feedback == ReminderFeedback.snoozed)
        .map((r) => r.triggerAt)
        .whereType<DateTime>()
        .toList()
      ..sort();
    final until = snoozes.lastOrNull;
    void addAfterSnooze(DateTime? time, {required bool isStrong}) {
      if (time != null && (until == null || time.isAfter(until))) {
        add(item, time, isStrong: isStrong);
      }
    }

    add(item, until, isStrong: shouldUseStrongAlarm(item, true));
    if (!dueAtSuppressed) {
      addAfterSnooze(item.dueAt, isStrong: shouldUseStrongAlarm(item, false));
    }
    for (final reminder in records) {
      if (!reminder.enabled ||
          (reminder.mode != ReminderMode.exact &&
              reminder.mode != ReminderMode.relative)) {
        continue;
      }
      final at = reminder.resolveTriggerAt(itemDueAt: item.dueAt);
      if (at != null &&
          reminder.lastFiredAt != null &&
          !reminder.lastFiredAt!.isBefore(at)) {
        continue;
      }
      addAfterSnooze(
        at,
        isStrong: shouldUseStrongAlarm(item, reminder.isStrong),
      );
    }
  }

  if (effectivePolicy.digestEnabled) {
    final openItems = ItemRepository(db).listItems(
      status: ItemStatus.todo,
      includeSuspended: false,
      limit: -1,
      now: now,
    );
    if (openItems.isNotEmpty) {
      final localNow = now.toLocal();
      var digestLocal = effectivePolicy.digestAt.onDay(localNow);
      if (!digestLocal.isAfter(localNow)) {
        digestLocal = effectivePolicy.digestAt.onDay(
          DateTime(localNow.year, localNow.month, localNow.day + 1),
        );
      }
      String two(int v) => v.toString().padLeft(2, '0');
      final dayKey =
          '${digestLocal.year}-${two(digestLocal.month)}-${two(digestLocal.day)}';
      final hm = '${two(digestLocal.hour)}${two(digestLocal.minute)}';
      final preview = openItems.take(3).map((i) => i.title).join('、');
      // 键中包含触发时刻与确定性 FNV-1a 摘要哈希，避免 Dart Object.hash 跨进程重启随机导致重复重排。
      final summaryHash = _fnv1a32('${openItems.length}|$preview') & 0xFFFFFF;
      final digestItem = Item(
        id: '@today',
        title: '今天还有 ${openItems.length} 件事没完成',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        createdAt: now,
        updatedAt: now,
      );
      result['digest|$dayKey|$hm|${summaryHash.toRadixString(16)}'] = (
        item: digestItem,
        fireAt: digestLocal.toUtc(),
        isStrong: false,
        isDigest: true,
        customTitle: '今天还有 ${openItems.length} 件事没完成',
        customBody: preview,
      );
    }
  }
  return result;
}

class ReminderCoordinator extends ChangeNotifier {
  ReminderCoordinator({
    required SeqDatabase db,
    required NotificationService notifications,
    Clock clock = const SystemClock(),
    this.capacity,
    ReminderPolicy? Function()? policyProvider,
    Future<ReminderPolicy?> Function()? policyLoader,
    AlarmBridge? alarmBridge,
  })  : assert(capacity == null || capacity > 0),
        _db = db,
        _notifications = notifications,
        _clock = clock,
        _policyProvider = policyProvider,
        _policyLoader = policyLoader,
        _alarmBridge = alarmBridge,
        plans = NotificationPlanRepository(db);

  final SeqDatabase _db;
  final NotificationService _notifications;
  final Clock _clock;
  final int? capacity;
  final ReminderPolicy? Function()? _policyProvider;
  final Future<ReminderPolicy?> Function()? _policyLoader;
  final AlarmBridge? _alarmBridge;
  final NotificationPlanRepository plans;
  final Map<int, bool> _scheduledStrongChannels = <int, bool>{};
  Future<void> _tail = Future.value();
  Timer? _timer;
  bool _paused = false;
  bool _polling = false;
  bool _stopped = false;
  String? error;
  bool checked = false;
  int deferredCount = 0;

  ReminderPolicy? _readSyncPolicy() {
    final provider = _policyProvider;
    if (provider == null) return null;
    try {
      return provider();
    } catch (_) {
      return null;
    }
  }

  Future<ReminderPolicy?> _loadPolicy() async {
    final loader = _policyLoader;
    // 默认未注入策略读取器时返回 null：既不生成晚间汇总，也不顺延勿扰，避免影响既有测试。
    if (loader == null) return null;
    try {
      return await loader();
    } catch (_) {
      return null;
    }
  }

  /// 安排一条延迟测试提醒（默认 5 秒后试响），不污染事项数据表。
  Future<void> scheduleTestReminder({
    Duration delay = const Duration(seconds: 5),
  }) async {
    final granted = await _notifications.requestPermission();
    if (!granted) {
      throw StateError('通知权限未启用');
    }
    final fireAt = _clock.now().add(delay);
    await _notifications.schedule(
      NotificationRequest(
        id: 990001,
        title: '序点测试提醒',
        body: '提醒通道工作正常，点击返回序点。',
        fireAt: fireAt,
        itemId: '@today',
        actions: const [],
      ),
    );
  }

  /// 本机稍后提醒只覆盖此前的通知，不移动事项截止日期或生成同步操作。
  Future<void> snooze(
    String itemId, {
    Duration delay = const Duration(hours: 1),
  }) async {
    if (_stopped || _paused || delay <= Duration.zero) {
      throw StateError('当前无法稍后提醒');
    }
    _db.transaction(() {
      if (!ItemRepository(_db).remindable(now: _clock.now()).any((item) => item.id == itemId)) {
        throw StateError('事项已完成、删除或不可提醒');
      }
      final repo = ReminderRepository(_db);
      final snoozes = repo
          .forItem(itemId)
          .where((r) =>
              r.mode == ReminderMode.exact &&
              r.feedback == ReminderFeedback.snoozed)
          .toList();
      final previous = snoozes.firstOrNull;
      for (final old in snoozes.skip(1)) {
        if (old.enabled) repo.update(old.copyWith(enabled: false));
      }
      final reminder = Reminder(
        id: previous?.id ?? '',
        itemId: itemId,
        mode: ReminderMode.exact,
        triggerAt: _clock.now().add(delay),
        isStrong: true,
        feedback: ReminderFeedback.snoozed,
        snoozeCount: (previous?.snoozeCount ?? 0) + 1,
      );
      if (previous == null) {
        repo.insert(reminder);
      } else {
        repo.update(reminder);
      }
    });
    await reconcile();
  }

  // 主引擎轮询共享数据库，也覆盖便签子引擎及同步写入。
  Future<void> start() {
    if (_stopped) return Future.value();
    _paused = false;
    // 系统可能在应用停止期间清空闹钟，以原ID恢复可覆盖的未来计划。
    for (final plan in plans.active()) {
      if (plan.state == 'scheduled' && plan.fireAt.isAfter(_clock.now())) {
        plans.setState(plan.id, 'pending');
      }
    }
    _timer ??= Timer.periodic(const Duration(seconds: 5), (_) {
      if (_polling || _paused || _stopped) return;
      _polling = true;
      unawaited(reconcile().whenComplete(() => _polling = false));
    });
    return reconcile();
  }

  Future<void> pause() async {
    _timer?.cancel();
    _timer = null;
    _paused = true;
    await _tail;
  }

  Future<void> reconcile() => _tail = _tail.then((_) async {
        if (_stopped || _paused) return;
        try {
          final granted = await _notifications.requestPermission();
          if (_stopped) return;
          final policy = _policyLoader != null
              ? await _loadPolicy()
              : _readSyncPolicy();
          if (_stopped) return;
          await _apply(granted, policy);
          error = granted ? null : '通知权限未启用';
        } catch (e) {
          error = '提醒调度失败：$e';
        }
        checked = true;
        if (!_stopped) notifyListeners();
      });

  Future<void> _cancelBoth(int planId) async {
    await _notifications.cancel(planId);
    final bridge = _alarmBridge;
    if (bridge != null) {
      await bridge.cancel(planId);
    }
  }

  Future<void> _apply(bool granted, ReminderPolicy? policy) async {
    final now = _clock.now();
    final valid = reminderPlans(
      _db,
      now,
      includePast: true,
      policy: policy,
    );
    final desired = Map.fromEntries(
      valid.entries.where((e) => e.value.fireAt.isAfter(now)),
    );
    // 仍存在未到期的强闹钟阶段时，禁止在清理前序失效阶段时连坐取消同事项后续强闹钟。
    final activeDesiredItemIds = <String>{
      for (final p in desired.values)
        if (!p.isDigest && p.isStrong && p.fireAt.isAfter(now)) p.item.id,
    };
    final pendingCatchUp = _prepareCatchUp(valid);
    for (final entry in desired.entries) {
      plans.ensure(
        key: entry.key,
        itemId: entry.value.item.id,
        fireAt: entry.value.fireAt,
      );
    }
    final hasOverdue = valid.values.any(
      (value) => !value.isDigest && !value.fireAt.isAfter(_clock.now()),
    );
    bool wanted(NotificationPlan plan) =>
        desired.containsKey(plan.key) ||
        (plan.key.startsWith('catchup|') &&
            (plan.state != 'scheduled' || plan.fireAt.isAfter(_clock.now())
                ? plan.key == pendingCatchUp
                : hasOverdue));
    final active = plans.active();
    final eligible = active
        .where((p) =>
            wanted(p) &&
            (p.state != 'scheduled' || p.fireAt.isAfter(_clock.now())))
        .toList()
      ..sort((a, b) {
        // 容量受限时业务事项提醒优先于晚间汇总，避免 digest 挤占槽位。
        final aDigest = a.key.startsWith('digest|') ? 1 : 0;
        final bDigest = b.key.startsWith('digest|') ? 1 : 0;
        if (aDigest != bDigest) return aDigest.compareTo(bDigest);
        final order = a.fireAt.compareTo(b.fireAt);
        return order == 0 ? a.id.compareTo(b.id) : order;
      });
    final selected =
        eligible.take(capacity ?? eligible.length).map((p) => p.id).toSet();
    deferredCount = eligible.length - selected.length;
    for (final plan in active) {
      final value = desired[plan.key];
      final expectedStrongChannel = _alarmBridge != null &&
          !plan.key.startsWith('catchup|') &&
          value != null &&
          !value.isDigest &&
          value.isStrong;
      final channelChanged = plan.state == 'scheduled' &&
          value != null &&
          !value.isDigest &&
          _scheduledStrongChannels.containsKey(plan.id) &&
          _scheduledStrongChannels[plan.id] != expectedStrongChannel;
      if (!channelChanged &&
          plan.state == 'scheduled' &&
          !plan.fireAt.isAfter(_clock.now()) &&
          (valid.containsKey(plan.key) ||
              (plan.key.startsWith('catchup|') && hasOverdue))) {
        plans.setState(plan.id, 'retired');
        _scheduledStrongChannels.remove(plan.id);
        continue;
      }
      if (!wanted(plan) ||
          channelChanged ||
          plan.state == 'cancel_pending' ||
          (!selected.contains(plan.id) && plan.state == 'scheduled')) {
        plans.setState(plan.id, 'cancel_pending');
        await _cancelBoth(plan.id);
        // 仅当该事项不再有任何未来强闹钟计划时，才清理原生锁屏页重排的「10 分钟后再响」闹钟。
        if (!wanted(plan) &&
            plan.itemId != '@today' &&
            !activeDesiredItemIds.contains(plan.itemId)) {
          await _alarmBridge?.cancelForItem?.call(plan.itemId);
        }
        _scheduledStrongChannels.remove(plan.id);
        if (_stopped) return;
        plans.setState(plan.id, wanted(plan) ? 'pending' : 'retired');
      }
    }
    if (!granted) return;
    final pending = plans.active()
      ..sort((a, b) => a.fireAt.compareTo(b.fireAt));
    for (final plan in pending) {
      if (_stopped) return;
      if (plan.state != 'pending' || !selected.contains(plan.id)) continue;
      final value = desired[plan.key];
      final catchUp = plan.key.startsWith('catchup|');
      if (value == null && !catchUp) continue;
      final fireAt = plan.fireAt.isAfter(_clock.now())
          ? plan.fireAt
          : _clock.now().add(const Duration(seconds: 1));
      final bridge = _alarmBridge;
      if (bridge != null &&
          !catchUp &&
          value != null &&
          !value.isDigest &&
          value.isStrong) {
        // 强闹钟仅经由原生 AlarmManager 调度，跳过本地通知以防双响。
        await bridge.schedule(
          plan.id,
          plan.itemId,
          value.item.title,
          fireAt,
        );
        _scheduledStrongChannels[plan.id] = true;
      } else {
        await _notifications.schedule(
          NotificationRequest(
            id: plan.id,
            title: catchUp
                ? '启动时发现${plan.key.split('|').last}项漏期提醒'
                : (value!.customTitle ?? value.item.title),
            body: catchUp
                ? '点击查看今日事项'
                : (value!.customBody ?? '事项到期提醒'),
            fireAt: fireAt,
            itemId: plan.itemId,
            actions: const [],
          ),
        );
        _scheduledStrongChannels[plan.id] = false;
      }
      if (_stopped) return;
      plans.setState(plan.id, 'scheduled');
    }
  }

  String? _prepareCatchUp(Map<String, PlannedReminder> valid) {
    return _db.transaction(() {
      final missed = <NotificationPlan>[];
      final overdue = <int, NotificationPlan>{};
      for (final entry in valid.entries) {
        // 晚间汇总过期不应作为漏期事项补报。
        if (entry.key.startsWith('digest|') || entry.value.isDigest) continue;
        final value = entry.value;
        if (value.fireAt.isAfter(_clock.now())) continue;
        final plan = plans.ensure(
          key: entry.key,
          itemId: value.item.id,
          fireAt: value.fireAt,
          reactivate: false,
        );
        overdue[plan.id] = plan;
        if (plan.state == 'pending') {
          missed.add(plan);
          plans.setState(plan.id, 'retired');
        }
      }
      final pending = plans
          .active()
          .where((p) =>
              p.key.startsWith('catchup|') &&
              (p.state != 'scheduled' || p.fireAt.isAfter(_clock.now())))
          .toList();
      final members = missed.map((p) => p.id).toSet();
      for (final group in pending) {
        final encoded = group.key.split('|')[1];
        if (!encoded.startsWith('v2:')) {
          // 旧格式未记录完整成员，重建尚未投递的当前有效汇总。
          members.addAll(overdue.keys);
        } else {
          members.addAll(
            encoded
                .substring(3)
                .split(',')
                .map(int.parse)
                .where(overdue.containsKey),
          );
        }
      }
      if (members.isEmpty) return null;
      final ids = members.toList()..sort();
      final count = ids.map((id) => overdue[id]!.itemId).toSet().length;
      final key = 'catchup|v2:${ids.join(',')}|$count';
      plans.ensure(
        key: key,
        itemId: '@today',
        fireAt: _clock.now().add(const Duration(seconds: 1)),
        reactivate: pending.isNotEmpty,
      );
      return key;
    });
  }

  @override
  void dispose() {
    _stopped = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// 跨进程稳定的 32 位 FNV-1a 哈希，用于晚间汇总去重键。
int _fnv1a32(String input) {
  var hash = 0x811c9dc5;
  for (final unit in input.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash;
}
