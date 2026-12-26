import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';

typedef WidgetDataWriter = Future<void> Function(String key, String value);
typedef WidgetUpdater = Future<void> Function({
  String? androidName,
  String? iOSName,
});

/// 桌面 / 锁屏小组件：就地升级支持暖纸便签墙摘要与待办清单，点击直达快速记录。
class MobileWidgetService implements WidgetService {
  const MobileWidgetService({this.saveData, this.updateProvider});

  final WidgetDataWriter? saveData;
  final WidgetUpdater? updateProvider;

  static const _androidProvider = 'TodayWidgetProvider';
  static const _boardProvider = 'BoardWidgetProvider';
  static const _iosKind = 'SeqPointTodayWidget';

  @override
  Future<void> updateTodayCount(int count) async {
    try {
      await HomeWidget.saveWidgetData<int>('today_count', count);
      await HomeWidget.updateWidget(
        androidName: _androidProvider,
        iOSName: _iosKind,
      );
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  /// 同步暖纸便签墙桌面小组件数据（最多 5 条未挂起待办与 2 张置顶/活跃便签）。
  Future<void> syncBoardWidget(SeqDatabase db, {DateTime? now}) async {
    final current = now ?? DateTime.now();
    final itemRepo = ItemRepository(db);
    final noteRepo = NoteRepository(db);
    final openItems = itemRepo.listItems(
      status: ItemStatus.todo,
      includeSuspended: false,
      limit: -1,
      now: current,
    );
    openItems.sort((a, b) {
      final ad = a.dueAt, bd = b.dueAt;
      if (ad == null && bd == null) return a.priority.index.compareTo(b.priority.index);
      if (ad == null) return 1;
      if (bd == null) return -1;
      return ad.compareTo(bd);
    });
    final overdueCount =
        openItems.where((i) => i.isOverdue(current)).length;
    final todayRemaining = itemRepo.dueThroughTodayCount(current);

    final activeNotes = noteRepo.active()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });

    String formatDueShort(DateTime? due) {
      if (due == null) return '';
      final l = due.toLocal();
      String two(int v) => v.toString().padLeft(2, '0');
      final today = DateTime(current.year, current.month, current.day);
      final day = DateTime(l.year, l.month, l.day);
      final clock = '${two(l.hour)}:${two(l.minute)}';
      if (day == today) return clock;
      return '${l.month}/${l.day} $clock';
    }

    final payload = <String, Object?>{
      'todayRemaining': todayRemaining,
      'overdueCount': overdueCount,
      'updatedAt': current.toUtc().toIso8601String(),
      'items': [
        for (final item in openItems.take(5))
          <String, Object?>{
            'id': item.id,
            'title': item.title,
            'dueLabel': formatDueShort(item.dueAt),
            'important': item.isImportant,
            'overdue': item.isOverdue(current),
          },
      ],
      'pinnedNotes': [
        for (final note in activeNotes.take(2))
          <String, Object?>{
            'id': note.id,
            'title': note.title?.trim().isNotEmpty == true
                ? note.title!.trim()
                : note.lines
                    .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '无标题便签')
                    .trim(),
            'snippet': note.rawContent.replaceAll('\n', ' ').trim(),
          },
      ],
    };

    final encoded = jsonEncode(payload);
    try {
      if (saveData != null) {
        await saveData!('board_payload', encoded);
      } else {
        await HomeWidget.saveWidgetData<String>('board_payload', encoded);
      }
      if (updateProvider != null) {
        await updateProvider!(androidName: _boardProvider, iOSName: _iosKind);
      } else {
        await HomeWidget.updateWidget(
          androidName: _boardProvider,
          iOSName: _iosKind,
        );
      }
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  @override
  Future<bool> isAdded() async {
    // 各平台都没有可靠的"是否已添加"查询，只能按未添加处理。
    return false;
  }
}

/// 系统分享接入："发送到序点"。
class MobileShareIntake implements ShareIntake {
  MobileShareIntake();

  final _texts = StreamController<String>.broadcast();
  final _images = StreamController<List<String>>.broadcast();
  StreamSubscription<List<SharedMediaFile>>? _sub;

  @override
  Stream<String> get texts => _texts.stream;

  @override
  Stream<List<String>> get imagePaths => _images.stream;

  Future<void> init() async {
    _sub = ReceiveSharingIntent.instance.getMediaStream().listen(_emit);
    // 冷启动时的首条分享。
    final initial = await ReceiveSharingIntent.instance.getInitialMedia();
    if (initial.isNotEmpty) {
      _emit(initial);
      unawaited(ReceiveSharingIntent.instance.reset());
    }
  }

  void _emit(List<SharedMediaFile> files) {
    if (files.isEmpty) return;
    final images = <String>[];
    for (final f in files) {
      if (f.type == SharedMediaType.text || f.type == SharedMediaType.url) {
        _texts.add(f.path);
      } else if (f.type == SharedMediaType.image) {
        images.add(f.path);
      }
    }
    if (images.isNotEmpty) _images.add(images);
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    await _texts.close();
    await _images.close();
  }
}

/// 长按 App 图标的快捷动作。
class MobileQuickActionsService implements QuickActionsService {
  MobileQuickActionsService();

  final _selections = StreamController<QuickActionType>.broadcast();
  final _actions = const QuickActions();

  @override
  Stream<QuickActionType> get selections => _selections.stream;

  @override
  Future<void> register() async {
    // initialize 注册回调后立即返回，不需要等待。
    unawaited(_actions.initialize((type) {
      final action = switch (type) {
        'quick_note' => QuickActionType.quickNote,
        'voice_note' => QuickActionType.voiceNote,
        _ => null,
      };
      if (action != null) _selections.add(action);
    }));
    await _actions.setShortcutItems(const [
      ShortcutItem(type: 'quick_note', localizedTitle: '快速记录'),
      ShortcutItem(type: 'voice_note', localizedTitle: '语音速记'),
    ]);
  }

  Future<void> dispose() => _selections.close();
}
