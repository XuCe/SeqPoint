import 'dart:async';

import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../app/app_scope.dart';
import '../platform/android_alarm_bridge.dart';
import '../theme/seq_tokens.dart';
import 'reminder_policy_store.dart';
import 'settings_scaffold.dart';

/// 提醒设置：工作时段、勿扰时段、晚间汇总、每日上限、P0 穿透、强闹钟、5 秒试响与 Android ROM 诊断。
class ReminderSettingsPage extends StatefulWidget {
  const ReminderSettingsPage({
    super.key,
    this.loadPolicy,
    this.loadRomDiagnostics,
  });

  final Future<ReminderPolicyStore> Function()? loadPolicy;
  final Future<RomDiagnosticsInfo?> Function()? loadRomDiagnostics;

  @override
  State<ReminderSettingsPage> createState() => _ReminderSettingsPageState();
}

class _ReminderSettingsPageState extends State<ReminderSettingsPage>
    with WidgetsBindingObserver {
  ReminderPolicyStore? _store;
  ReminderPolicy _policy = const ReminderPolicy();
  RomDiagnosticsInfo? _rom;
  bool _testing = false;
  bool _testingStrong = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_init());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshRomDiagnostics());
    }
  }

  Future<void> _refreshRomDiagnostics() async {
    try {
      final loader = widget.loadRomDiagnostics ??
          (AndroidAlarmBridge.supported
              ? AndroidAlarmBridge.getRomDiagnostics
              : null);
      if (loader != null) {
        final info = await loader();
        if (mounted) setState(() => _rom = info);
      }
    } catch (_) {}
  }

  Future<void> _testStrongAlarm() async {
    if (!AndroidAlarmBridge.supported || _testingStrong) return;
    setState(() => _testingStrong = true);
    try {
      await AndroidAlarmBridge.scheduleAlarm(
        990002,
        '@today',
        '序点强闹钟测试',
        DateTime.now().add(const Duration(seconds: 5)),
      );
      _notice('已排定测试强闹钟，5 秒后全屏响铃');
    } catch (e) {
      _notice('强闹钟排定失败：$e');
    } finally {
      if (mounted) setState(() => _testingStrong = false);
    }
  }

  Future<void> _openSystemSetting(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      _notice('无法打开系统设置页：$e');
    }
  }

  Future<void> _init() async {
    try {
      final store = await (widget.loadPolicy ?? ReminderPolicyStore.open)();
      if (mounted) {
        setState(() {
          _store = store;
          _policy = store.read();
        });
      }
    } catch (_) {
      // 未初始化 SharedPreferences 的环境下安全保留默认值。
    }
    await _refreshRomDiagnostics();
  }

  void _notice(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _save(ReminderPolicy next) async {
    final previous = _policy;
    setState(() => _policy = next);
    try {
      final store =
          _store ?? await (widget.loadPolicy ?? ReminderPolicyStore.open)();
      _store = store;
      await store.save(next);
      if (!mounted) return;
      final reminders = AppScope.of(context).reminders;
      if (reminders != null) unawaited(reminders.reconcile());
    } catch (_) {
      if (mounted) setState(() => _policy = previous);
      _notice('保存提醒策略失败，请重试');
    }
  }

  Future<void> _pickTime(
    TimeOfDayValue initial,
    ValueChanged<TimeOfDayValue> onPicked,
  ) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: initial.hour, minute: initial.minute),
    );
    if (picked == null || !mounted) return;
    onPicked(TimeOfDayValue(picked.hour, picked.minute));
  }

  Future<void> _testRing() async {
    final reminders = AppScope.of(context).reminders;
    if (reminders == null || _testing) {
      _notice('提醒服务未连接');
      return;
    }
    setState(() => _testing = true);
    try {
      await reminders.scheduleTestReminder();
      _notice('已排定测试提醒，5 秒后试响');
    } catch (e) {
      _notice('试响排定失败：$e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final reminders = scope.reminders;
    final rom = _rom;

    return SettingsScaffold(
      title: '提醒',
      footnote: '你亲手设定的提醒时间是强约束，智能策略不会延迟它，也不计入每日上限。'
          '所有偏好保存在本机，按设备独立生效。',
      children: [
        if (reminders == null)
          SettingsCard(
            icon: Icons.notifications_off_outlined,
            title: scope.notificationError ?? '系统通知未连接',
            subtitle: '请重新启动应用后再检查。',
          )
        else
          AnimatedBuilder(
            animation: reminders,
            builder: (_, _) {
              final ok = reminders.checked &&
                  reminders.error == null &&
                  reminders.deferredCount == 0;
              return SettingsCard(
                icon: ok
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_none,
                highlighted: ok,
                title: !reminders.checked
                    ? '正在检查系统通知'
                    : reminders.error ??
                        (reminders.deferredCount > 0
                            ? '部分提醒等待安排'
                            : '期限提醒已启用'),
                subtitle: reminders.deferredCount > 0
                    ? '系统最多保留${reminders.capacity}条待发通知，'
                        '另有${reminders.deferredCount}条等待安排。'
                        '请保持应用运行或定期打开，以补齐后续提醒。'
                    : '创建或改期后更新；完成或删除后撤销。',
                trailing: TextButton(
                  onPressed: () async {
                    await reminders.reconcile();
                  },
                  child: Text(!reminders.checked
                      ? '检查'
                      : reminders.error == null
                          ? '重新检查'
                          : '重试'),
                ),
              );
            },
          ),
        SettingsGroup(
          label: '一天的节奏',
          children: [
            _RangeRow(
              icon: Icons.work_outline,
              title: '工作时段',
              start: _policy.workStart,
              end: _policy.workEnd,
              onTapStart: () => _pickTime(
                _policy.workStart,
                (t) => _save(_policy.copyWith(workStart: t)),
              ),
              onTapEnd: () => _pickTime(
                _policy.workEnd,
                (t) => _save(_policy.copyWith(workEnd: t)),
              ),
            ),
            _RangeRow(
              icon: Icons.bedtime_outlined,
              title: '勿扰时段',
              subtitle: '这段时间内的普通提醒将自动顺延至结束时刻',
              start: _policy.quietStart,
              end: _policy.quietEnd,
              onTapStart: () => _pickTime(
                _policy.quietStart,
                (t) => _save(_policy.copyWith(quietStart: t)),
              ),
              onTapEnd: () => _pickTime(
                _policy.quietEnd,
                (t) => _save(_policy.copyWith(quietEnd: t)),
              ),
            ),
            SwitchListTile(
              value: _policy.digestEnabled,
              onChanged: (v) => _save(_policy.copyWith(digestEnabled: v)),
              secondary: const Icon(Icons.nights_stay_outlined, size: 20),
              title: const Text('晚间汇总提醒'),
              subtitle: Text('每天 ${_time(_policy.digestAt)} 汇总未完成事项'),
            ),
            if (_policy.digestEnabled)
              ListTile(
                leading: const SizedBox(width: 20),
                title: const Text('汇总时刻'),
                trailing: ActionChip(
                  label: Text(
                    _time(_policy.digestAt),
                    style: SeqFonts.monoStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () => _pickTime(
                    _policy.digestAt,
                    (t) => _save(_policy.copyWith(digestAt: t)),
                  ),
                ),
              ),
          ],
        ),
        SettingsGroup(
          label: '频率与强闹钟',
          children: [
            ListTile(
              leading: const Icon(
                Icons.repeat_rounded,
                size: 20,
                color: SeqTokens.inkSoft,
              ),
              title: const Text('智能提醒每日上限'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('同一件事最多提醒次数（1–5）'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (var cap = 1; cap <= 5; cap++)
                          ChoiceChip(
                            label: Text('$cap'),
                            visualDensity: VisualDensity.compact,
                            selected: _policy.maxSmartPerItemPerDay == cap,
                            onSelected: (_) => _save(
                              _policy.copyWith(maxSmartPerItemPerDay: cap),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SwitchListTile(
              value: _policy.allowP0Breakthrough,
              onChanged: (v) => _save(_policy.copyWith(allowP0Breakthrough: v)),
              secondary: const Icon(Icons.priority_high_rounded, size: 20),
              title: const Text('紧急事项穿透勿扰'),
              subtitle: const Text('仅对标记为 P0 紧急的事项生效'),
            ),
            SwitchListTile(
              value: _policy.strongAlarmForImportant,
              onChanged: (v) =>
                  _save(_policy.copyWith(strongAlarmForImportant: v)),
              secondary: const Icon(Icons.alarm_rounded, size: 20),
              title: const Text('重要事项默认强闹钟'),
              subtitle: const Text('Android 锁屏全屏响铃，避免被省电策略延迟'),
            ),
            ListTile(
              leading: const Icon(
                Icons.volume_up_outlined,
                size: 20,
                color: SeqTokens.inkSoft,
              ),
              title: const Text('通知链路自检'),
              subtitle: const Text('安排一条 5 秒后触发的测试通知'),
              trailing: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton(
                    onPressed: _testing || reminders == null ? null : _testRing,
                    child: const Text('测试提醒（5 秒后试响）'),
                  ),
                  if (AndroidAlarmBridge.supported)
                    OutlinedButton(
                      onPressed: _testingStrong ? null : _testStrongAlarm,
                      child: const Text('测试强闹钟（5 秒后）'),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (rom != null)
          SettingsCard(
            icon: Icons.security_outlined,
            title: '系统闹钟与后台保活诊断',
            subtitle: '识别设备：${rom.romLabel}（${rom.manufacturer}）\n'
                '为防止锁屏或杀后台漏响，请确保以下权限均已开启。',
            children: [
              _DiagTile(
                title: '精确闹钟权限',
                ok: rom.canExactAlarm,
                onFix: () => _openSystemSetting(
                  AndroidAlarmBridge.openExactAlarmSettings,
                ),
              ),
              _DiagTile(
                title: '锁屏全屏响铃权限',
                ok: rom.canFullScreenIntent,
                onFix: () => _openSystemSetting(
                  AndroidAlarmBridge.openFullScreenIntentSettings,
                ),
              ),
              _DiagTile(
                title: '忽略电池优化',
                ok: rom.ignoringBatteryOptimizations,
                onFix: () => _openSystemSetting(
                  AndroidAlarmBridge.openBatterySettings,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.rocket_launch_outlined, size: 20),
                title: const Text('自启动 / 后台运行设置'),
                subtitle: Text('前往 ${rom.romLabel} 系统管理页允许序点自启动'),
                trailing: TextButton(
                  onPressed: () => _openSystemSetting(
                    AndroidAlarmBridge.openAutostartSettings,
                  ),
                  child: const Text('去设置'),
                ),
              ),
            ],
          ),
      ],
    );
  }

  static String _time(TimeOfDayValue t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';
}

class _RangeRow extends StatelessWidget {
  const _RangeRow({
    required this.icon,
    required this.title,
    required this.start,
    required this.end,
    required this.onTapStart,
    required this.onTapEnd,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final TimeOfDayValue start;
  final TimeOfDayValue end;
  final VoidCallback onTapStart;
  final VoidCallback onTapEnd;

  static String _fmt(TimeOfDayValue t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => ListTile(
        leading: Icon(icon, size: 20, color: SeqTokens.inkSoft),
        title: Text(title),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (subtitle != null) ...[
                Text(subtitle!),
                const SizedBox(height: 6),
              ],
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ActionChip(
                    label: Text(
                      _fmt(start),
                      style: SeqFonts.monoStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: onTapStart,
                  ),
                  const Text('–', style: TextStyle(color: SeqTokens.inkMuted)),
                  ActionChip(
                    label: Text(
                      _fmt(end),
                      style: SeqFonts.monoStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: onTapEnd,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
}

class _DiagTile extends StatelessWidget {
  const _DiagTile({
    required this.title,
    required this.ok,
    required this.onFix,
  });

  final String title;
  final bool ok;
  final Future<void> Function() onFix;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: Icon(
          ok ? Icons.check_circle_outline : Icons.error_outline,
          size: 20,
          color: ok ? SeqTokens.goodInk : SeqTokens.dangerInk,
        ),
        title: Text(title),
        subtitle: Text(ok ? '已开启' : '未开启，可能影响准时响铃'),
        trailing: ok
            ? null
            : TextButton(onPressed: onFix, child: const Text('去开启')),
      );
}
