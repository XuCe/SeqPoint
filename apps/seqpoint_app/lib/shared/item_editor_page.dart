import 'dart:async';

import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../app/app_scope.dart';
import '../features/attachments/attachment_panel.dart';
import 'open_note.dart';

class ItemEditorPage extends StatefulWidget {
  const ItemEditorPage({super.key, required this.itemId});
  final String itemId;
  static Future<bool?> open(BuildContext context, String id) => Navigator.of(
    context,
  ).push<bool>(MaterialPageRoute(builder: (_) => ItemEditorPage(itemId: id)));
  @override
  State<ItemEditorPage> createState() => _ItemEditorPageState();
}

class _ItemEditorPageState extends State<ItemEditorPage> {
  final _title = TextEditingController();
  final _form = GlobalKey<FormState>();
  DateTime? _due;
  bool _dueEdited = false;
  Priority _priority = Priority.p4;
  String? _recurrence;
  DateTime? _suspendedUntil;
  AlarmOverride _alarmOverride = AlarmOverride.inherit;
  final Set<int> _selectedStages = <int>{};
  bool _stagesDirty = false;
  Item? _original;
  late String _committedTitle;
  bool _loaded = false;
  bool _missing = false;

  static const _stageChoices = <(int, String)>[
    (0, '准时'),
    (-10, '提前 10 分钟'),
    (-30, '提前 30 分钟'),
    (-60, '提前 1 小时'),
    (-120, '提前 2 小时'),
    (-1440, '提前 1 天'),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    final scope = AppScope.of(context);
    final item = scope.items.byId(widget.itemId);
    _loaded = true;
    if (item == null || item.deletedAt != null) {
      _missing = true;
      return;
    }
    _original = item;
    _title.text = item.title;
    _due = item.dueAt?.toLocal();
    _priority = item.priority;
    _recurrence = item.recurrence;
    _suspendedUntil = item.suspendedUntil;
    _alarmOverride = item.alarmOverride;
    _committedTitle = item.title;
    final db = scope.database;
    if (db != null) {
      final records = ReminderRepository(db).forItem(item.id);
      for (final r in records) {
        if (r.mode == ReminderMode.relative &&
            r.enabled &&
            r.offsetMinutes != null) {
          _selectedStages.add(r.offsetMinutes!);
        }
      }
      final explicitlyDisabledDue = records.any(
        (r) =>
            r.mode == ReminderMode.relative &&
            r.offsetMinutes == 0 &&
            !r.enabled,
      );
      if (item.dueAt != null && !explicitlyDisabledDue) {
        _selectedStages.add(0);
      }
    } else if (item.dueAt != null) {
      _selectedStages.add(0);
    }
    _title.addListener(_inferDue);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _inferDue() {
    final original = _original;
    if (original == null) return;
    final value = _title.value;
    if (_dueEdited ||
        !value.composing.isCollapsed ||
        value.text == _committedTitle) {
      return;
    }
    _committedTitle = value.text;
    const parser = TimeParser();
    final now = DateTime.now();
    final parsed = parser.parse(value.text, now);
    final keepOriginal =
        original.dueAt != null &&
        parsed?.matchedText == parser.parse(original.title, now)?.matchedText;
    setState(
      () => _due = keepOriginal
          ? original.dueAt!.toLocal()
          : parsed?.dateTime ?? original.dueAt?.toLocal(),
    );
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      fieldHintText: '年/月/日',
      initialEntryMode: MediaQuery.sizeOf(context).height < 500
          ? DatePickerEntryMode.inputOnly
          : DatePickerEntryMode.calendar,
      initialDate: _due ?? DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999),
    );
    if (date == null || !mounted) return;
    _dueEdited = true;
    setState(
      () => _due = DateTime(
        date.year,
        date.month,
        date.day,
        _due?.hour ?? 23,
        _due?.minute ?? 59,
      ),
    );
  }

  Future<void> _pickTime() async {
    final due = _due!;
    final time = await showTimePicker(
      context: context,
      initialEntryMode: MediaQuery.sizeOf(context).height < 500
          ? TimePickerEntryMode.inputOnly
          : TimePickerEntryMode.dial,
      initialTime: TimeOfDay.fromDateTime(due),
    );
    if (time == null || !mounted) return;
    _dueEdited = true;
    setState(
      () =>
          _due = DateTime(due.year, due.month, due.day, time.hour, time.minute),
    );
  }

  void _delete() {
    try {
      final scope = AppScope.of(context);
      scope.items.softDelete(widget.itemId);
      unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
      scope.sync?.requestSync();
      Navigator.of(context).pop(true);
    } catch (_) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('删除失败，请重试')));
    }
  }

  void _save() {
    final original = _original;
    if (original == null) return;
    if (!_title.value.composing.isCollapsed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先确认输入法候选词后再保存')),
      );
      return;
    }
    if (!(_form.currentState?.validate() ?? false)) return;
    try {
      final scope = AppScope.of(context);
      final db = scope.database;
      bool saveAtomic() {
        final saved = scope.noteService.saveItemEdits(
          original,
          title: _title.text.trim(),
          priority: _priority,
          dueAt: _due,
          recurrence: _recurrence,
          updateRecurrence: true,
          suspendedUntil: _suspendedUntil,
          updateSuspendedUntil: true,
          alarmOverride: _alarmOverride,
        );
        if (!saved) return false;
        if (db != null) {
          if (_due == null) {
            _clearRelativeReminders(db, widget.itemId);
          } else if (_stagesDirty) {
            _persistReminderStages(db, widget.itemId, _due!);
          }
        }
        return true;
      }
      final saved = db != null ? db.transaction(saveAtomic) : saveAtomic();
      if (!saved) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('事项已在其他窗口修改，请重新打开后核对')),
        );
        return;
      }
      unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
      scope.sync?.requestSync();
      Navigator.of(context).pop(true);
    } catch (_) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
    }
  }

  void _clearRelativeReminders(SeqDatabase db, String itemId) {
    final repo = ReminderRepository(db);
    db.transaction(() {
      for (final old in repo.forItem(itemId)) {
        if (old.mode == ReminderMode.relative) {
          repo.delete(old.id);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final original = _original;
    if (_missing || original == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('编辑事项')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('事项不存在或已删除'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('返回'),
              ),
            ],
          ),
        ),
      );
    }
    final scope = AppScope.of(context);
    final sourceNoteId = original.noteId;
    final hasSourceNote = sourceNoteId != null && scope.notes.byId(sourceNoteId) != null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('编辑事项'),
        actions: [
          TextButton(
            onPressed: _delete,
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('删除'),
          ),
          TextButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (scope.database case final database?)
              AttachmentPanel(
                database: database,
                itemId: widget.itemId,
                enabled: !scope.restoring,
              ),
            TextFormField(
              controller: _title,
              decoration: const InputDecoration(
                labelText: '事项标题',
                hintText: '例如：下周一提交报告、今晚八点开会',
              ),
              minLines: 1,
              maxLines: 3,
              validator: (value) =>
                  value == null || value.trim().isEmpty ? '请输入事项标题' : null,
            ),
            if (hasSourceNote)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => openNote(context, sourceNoteId),
                  icon: const Icon(Icons.sticky_note_2_outlined, size: 15),
                  label: const Text('查看来源便签'),
                ),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.calendar_today_outlined),
              title: const Text('截止日期'),
              subtitle: Text(
                _due == null
                    ? '未设置'
                    : '${_due!.year}/${_due!.month}/${_due!.day}',
              ),
              onTap: _pickDate,
            ),
            if (_due != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.access_time),
                title: const Text('截止时间'),
                subtitle: Text(TimeOfDay.fromDateTime(_due!).format(context)),
                onTap: _pickTime,
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    final now = DateTime.now();
                    setState(() {
                      _dueEdited = true;
                      _due = DateTime(now.year, now.month, now.day, 23, 59);
                    });
                  },
                  child: const Text('今天到期'),
                ),
                if (_due != null)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => setState(() {
                      _dueEdited = true;
                      _due = null;
                    }),
                    child: const Text('清除截止时间'),
                  ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('重要'),
              secondary: const Icon(Icons.star_outline),
              value: _priority == Priority.p0 || _priority == Priority.p1,
              onChanged: (value) =>
                  setState(() => _priority = value ? Priority.p1 : Priority.p4),
            ),
            if (_due != null) ...[
              const SizedBox(height: 6),
              _buildReminderStagesSection(),
            ],
            _buildRecurrenceSection(),
            const Divider(height: 24),
            _buildSuspendSection(),
          ],
        ),
      ),
    );
  }

  Widget _buildRecurrenceSection() {
    final anchor = _due ?? DateTime.now();
    final presets = <(String?, String)>[
      (null, '不重复'),
      ('daily', '每天'),
      ('weekdays', '工作日'),
      ('weekly:${anchor.weekday}', '每周'),
      ('biweekly:${anchor.weekday}', '双周'),
      ('monthly:${anchor.day}', '每月'),
    ];
    final knownRules = presets.map((e) => e.$1).toSet();
    final customRule = _recurrence != null && !knownRules.contains(_recurrence)
        ? _recurrence
        : null;
    final customLabel = customRule == null
        ? ''
        : RecurrenceCalculator.describe(customRule);

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.repeat_rounded, size: 18),
              SizedBox(width: 8),
              Text('重复周期', style: TextStyle(fontWeight: FontWeight.w500)),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (rule, label) in presets)
                ChoiceChip(
                  label: Text(label),
                  visualDensity: VisualDensity.compact,
                  selected: _recurrence == rule,
                  onSelected: (_) => setState(() => _recurrence = rule),
                ),
              if (customRule != null)
                ChoiceChip(
                  label: Text(customLabel.isEmpty ? customRule : customLabel),
                  visualDensity: VisualDensity.compact,
                  selected: true,
                  onSelected: (_) {},
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _persistReminderStages(SeqDatabase db, String itemId, DateTime dueLocal) {
    final now = DateTime.now();
    final repo = ReminderRepository(db);
    db.transaction(() {
      for (final old in repo.forItem(itemId)) {
        if (old.mode == ReminderMode.relative) {
          repo.delete(old.id);
        }
      }
      final dueIsFuture = dueLocal.isAfter(now);
      final sorted = _selectedStages.toList()..sort();
      for (final offset in sorted) {
        final fireAt = dueLocal.add(Duration(minutes: offset));
        // 截止时刻在未来时跳过已过去的阶段，防止保存后立刻补响过期通知。
        if (dueIsFuture && !fireAt.isAfter(now)) continue;
        repo.insert(
          Reminder(
            id: newId(),
            itemId: itemId,
            mode: ReminderMode.relative,
            offsetMinutes: offset,
            enabled: true,
          ),
        );
      }
      if (!_selectedStages.contains(0)) {
        repo.insert(
          Reminder(
            id: newId(),
            itemId: itemId,
            mode: ReminderMode.relative,
            offsetMinutes: 0,
            enabled: false,
          ),
        );
      }
    });
  }

  Widget _buildReminderStagesSection() {
    final important = _priority == Priority.p0 || _priority == Priority.p1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.notifications_active_outlined, size: 18),
            const SizedBox(width: 8),
            const Text('多阶段提醒', style: TextStyle(fontWeight: FontWeight.w500)),
            const Spacer(),
            TextButton(
              onPressed: () {
                setState(() {
                  _stagesDirty = true;
                  _selectedStages
                    ..clear()
                    ..addAll(
                      important ? const [-1440, -120, -30, 0] : const [-30, 0],
                    );
                });
              },
              child: const Text('按重要度推荐'),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (offset, label) in _stageChoices)
              FilterChip(
                label: Text(label),
                visualDensity: VisualDensity.compact,
                selected: _selectedStages.contains(offset),
                onSelected: (selected) {
                  setState(() {
                    _stagesDirty = true;
                    if (selected) {
                      _selectedStages.add(offset);
                    } else {
                      _selectedStages.remove(offset);
                    }
                  });
                },
              ),
          ],
        ),
        const SizedBox(height: 10),
        SegmentedButton<AlarmOverride>(
          segments: const [
            ButtonSegment(value: AlarmOverride.inherit, label: Text('跟随默认')),
            ButtonSegment(value: AlarmOverride.on, label: Text('强闹钟')),
            ButtonSegment(value: AlarmOverride.off, label: Text('普通通知')),
          ],
          selected: {_alarmOverride},
          onSelectionChanged: (values) =>
              setState(() => _alarmOverride = values.first),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Future<void> _pickSuspendDate() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      fieldHintText: '年/月/日',
      initialDate: DateTime(now.year, now.month, now.day + 1),
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(9999),
    );
    if (date == null || !mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 9, minute: 0),
    );
    if (!mounted) return;
    final hour = pickedTime?.hour ?? 9;
    final minute = pickedTime?.minute ?? 0;
    setState(
      () => _suspendedUntil = DateTime(
        date.year,
        date.month,
        date.day,
        hour,
        minute,
      ).toUtc(),
    );
  }

  Widget _buildSuspendSection() {
    final nowUtc = DateTime.now().toUtc();
    final active = _suspendedUntil != null && _suspendedUntil!.isAfter(nowUtc);
    final isIndefinite = active && _suspendedUntil!.year >= 9999;
    final subtitle = !active
        ? '暂缓出现在今日/逾期列表，也不触发提醒'
        : isIndefinite
            ? '已无限期挂起'
            : () {
                final l = _suspendedUntil!.toLocal();
                String two(int v) => v.toString().padLeft(2, '0');
                return '挂起至 ${l.year}/${two(l.month)}/${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
              }();
    final now = DateTime.now();
    final tomorrow9 = DateTime(now.year, now.month, now.day + 1, 9).toUtc();
    final daysToNextMonday = 8 - now.weekday;
    final nextMonday9 =
        DateTime(now.year, now.month, now.day + daysToNextMonday, 9).toUtc();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.pause_circle_outline),
          title: const Text('挂起 / 搁置'),
          subtitle: Text(subtitle),
          trailing: active
              ? TextButton(
                  onPressed: () => setState(() => _suspendedUntil = null),
                  child: const Text('立即恢复'),
                )
              : null,
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('明天 09:00'),
              selected: active && _suspendedUntil == tomorrow9,
              onSelected: (_) => setState(() => _suspendedUntil = tomorrow9),
            ),
            ChoiceChip(
              label: const Text('下周一 09:00'),
              selected: active && _suspendedUntil == nextMonday9,
              onSelected: (_) => setState(() => _suspendedUntil = nextMonday9),
            ),
            ActionChip(
              label: const Text('自定义唤醒日期'),
              onPressed: _pickSuspendDate,
            ),
            ChoiceChip(
              label: const Text('无限期挂起'),
              selected: isIndefinite,
              onSelected: (_) => setState(
                () => _suspendedUntil = Item.indefiniteSuspendUtc,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
