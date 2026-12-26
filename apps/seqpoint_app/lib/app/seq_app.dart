import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import '../settings/sync_settings_page.dart';
import '../sync/device_join_link.dart';
import '../sync/hosted_invite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';

import '../desktop/desktop_shell.dart';
import '../desktop/sticky/sticky_window.dart';
import '../desktop/sticky/note_editor.dart';
import '../main.dart' show isDesktop;
import '../mobile/mobile_shell.dart';
import '../mobile/note_detail_page.dart';
import '../mobile/quick_capture_page.dart';
import '../mobile/today_page.dart';
import '../shared/item_editor_page.dart';
import '../theme/seq_theme.dart';
import '../platform/android_alarm_bridge.dart';
import '../platform/mobile_capture.dart';
import '../platform/secure_secret_store.dart';
import '../settings/reminder_policy_store.dart';
import '../sync/app_sync_service.dart';
import '../sync/sync_reconciliation.dart';
import '../sync/sync_pairing_page.dart';
import 'app_scope.dart';
import 'bootstrap.dart';
import 'reminder_coordinator.dart';

typedef AppSyncServiceFactory = AppSyncService Function(
    SeqDatabase db, Directory root, Future<void> Function() onCommittedChange);

/// 应用根组件。启动时先装配核心层，再按端分流到桌面壳或移动壳。
class SeqApp extends StatefulWidget {
  const SeqApp({super.key, this.windows, this.hotkeys, this.tray,
    this.notifications, this.notificationError, this.notificationCapacity, this.syncFactory,
    this.title = '序点'})
    : _stickyNoteId = null,
      onClose = null;

  /// 桌面便签子窗口。
  const SeqApp.sticky({
    super.key,
    required String noteId,
    this.title = '序点',
    this.windows,
    this.onClose,
  }) : _stickyNoteId = noteId,
       hotkeys = null,
       notifications = null,
       notificationError = null,
       notificationCapacity = null,
       syncFactory = null,
       tray = null;

  final String title;
  final String? _stickyNoteId;
  final WindowService? windows;
  final HotkeyService? hotkeys;
  final TrayService? tray;
  final NotificationService? notifications;
  final String? notificationError;
  final int? notificationCapacity;
  final VoidCallback? onClose;
  final AppSyncServiceFactory? syncFactory;

  /// 是否为快速记录桌面小组件深链。
  static bool isCaptureDeepLink(String? raw) {
    if (raw == null || raw.isEmpty) return false;
    if (raw == '/capture') return true;
    final uri = Uri.tryParse(raw);
    if (uri == null) return false;
    return uri.scheme == 'seqpoint' &&
        (uri.host == 'capture' ||
            (uri.host == 'open' && uri.path == '/capture') ||
            uri.path == '/capture');
  }

  @override
  State<SeqApp> createState() => _SeqAppState();
}

class _SeqAppState extends State<SeqApp> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<({String itemId, NotificationAction action})>? _responses;
  StreamSubscription<void>? _dataChanges;
  MobileShareIntake? _shareIntake;
  StreamSubscription<String>? _sharedTexts;
  StreamSubscription<List<String>>? _sharedImages;
  VoidCallback? _policyListener;
  ReminderCoordinator? _reminders;
  ReminderPolicyStore? _policyStore;
  Timer? _autoBackupTimer;
  Timer? _widgetSyncTimer;
  ReminderPolicy? _cachedPolicy;
  AppSyncService? _sync;
  SyncReconciliation? _syncReconciliation;
  Future<void>? _lifecycleDrain;
  int _syncRevision = 0;
  Bootstrap? _currentBoot;
  bool _restoring = false;
  bool _quitting = false;
  Object? _fatalDatabaseError;
  late final Future<Bootstrap> _boot = getApplicationSupportDirectory().then((
    directory,
  ) async {
    final stickyWindow = widget._stickyNoteId != null;
    if (!stickyWindow) await directory.create(recursive: true);
    final boot = await Bootstrap.run(
      dbPath: '${directory.path}${Platform.pathSeparator}seqpoint.db',
      stickyWindow: stickyWindow,
    );
    if (!mounted) {
      boot.dispose();
      return boot;
    }
    _currentBoot = boot;
    if (widget._stickyNoteId == null) {
      _policyListener = () {
        final policy = ReminderPolicyStore.changes.value;
        if (mounted && policy != null) {
          _cachedPolicy = policy;
          unawaited(_reminders?.reconcile() ?? Future<void>.value());
        }
      };
      ReminderPolicyStore.changes.addListener(_policyListener!);
      unawaited(() async {
        try {
          final store = await ReminderPolicyStore.open();
          if (mounted && identical(boot, _currentBoot)) {
            _policyStore = store;
            _cachedPolicy = store.read();
            unawaited(_reminders?.reconcile() ?? Future<void>.value());
          }
        } catch (_) {}
      }());
    }
    final notifications = widget.notifications;
    if (mounted && widget._stickyNoteId == null && notifications != null) {
      _restartReminders(boot);
      _responses = notifications.responses.listen((event) {
        unawaited(_openNotification(event.itemId));
      });
      unawaited(_readLaunchNotification(notifications));
      if (Platform.isAndroid) {
        AndroidAlarmBridge.setHandledItemListener((itemId) {
          unawaited(() async {
            // 主动消费原生缓存的 pendingHandledItemId，避免后续 onNewIntent 重复弹出旧事项。
            final consumed = await AndroidAlarmBridge.takeHandledItemId();
            final target = (consumed != null && consumed.isNotEmpty) ? consumed : itemId;
            await _openNotification(target);
          }());
        });
        unawaited(_readAndroidHandledAlarmItem());
      }
    }
    if (widget._stickyNoteId == null) {
      _mountSync(boot, directory);
      _scheduleAutoBackup(boot, directory);
      if (Platform.isAndroid || Platform.isIOS) {
        _mountMobileShareIntake();
      }
      if (Platform.isAndroid) {
        unawaited(const MobileWidgetService().syncBoardWidget(boot.db));
      }
      if (_desktopInvites) WidgetsBinding.instance.addPostFrameCallback((_) => _takeDesktopInvite());
    }
    return boot;
  });

  void _mountMobileShareIntake() {
    final intake = MobileShareIntake();
    _shareIntake = intake;
    _sharedTexts = intake.texts.listen((text) {
      final trimmed = text.trim();
      final boot = _currentBoot;
      if (trimmed.isEmpty || boot == null || !mounted || _restoring || _quitting) return;
      boot.noteService.capture(trimmed);
      if (mounted) {
        setState(() => _syncRevision++);
        _scheduleWidgetSync();
        _sync?.requestSync();
        _notice('已将系统分享内容保存到随手记');
      }
    });
    _sharedImages = intake.imagePaths.listen((paths) {
      final boot = _currentBoot;
      if (paths.isEmpty || boot == null || !mounted || _restoring || _quitting) return;
      final note = boot.noteService.capture(paths.length == 1 ? '分享图片' : '分享 ${paths.length} 张图片');
      setState(() => _syncRevision++);
      _scheduleWidgetSync();
      _sync?.requestSync();
      final nav = _navigator.currentState;
      if (nav != null && !_hasEditingPage()) {
        unawaited(nav.push<void>(MaterialPageRoute(
          builder: (_) => NoteDetailPage(noteId: note.id),
        )));
      }
      _notice('已从系统分享创建便签，请在详情页查看或添加附件');
    });
    unawaited(intake.init().catchError((Object _) {}));
  }

  void _scheduleAutoBackup(Bootstrap boot, Directory directory) {
    _autoBackupTimer?.cancel();
    _autoBackupTimer = Timer(const Duration(seconds: 2), () {
      _autoBackupTimer = null;
      if (!mounted || _restoring || _quitting || !identical(boot, _currentBoot)) {
        return;
      }
      try {
        final autoDir = Directory('${directory.path}${Platform.pathSeparator}auto-backups');
        final now = DateTime.now();
        final name = 'seqpoint-'
            '${now.year.toString().padLeft(4, '0')}-'
            '${now.month.toString().padLeft(2, '0')}-'
            '${now.day.toString().padLeft(2, '0')}.snapshot.db';
        final todayFile = File('${autoDir.path}${Platform.pathSeparator}$name');
        if (!todayFile.existsSync()) {
          SnapshotService(boot.db).createDailySync(autoDir, keep: 7);
        }
      } catch (_) {
        // 自动滚动备份失败不阻塞正常使用。
      }
    });
  }

  Future<void> _readLaunchNotification(NotificationService service) async {
    try {
      final id = await service.takeLaunchItem();
      if (id != null && id.isNotEmpty) await _openNotification(id);
    } catch (e) {
      _notice('读取通知点击失败：$e');
    }
  }

  Future<void> _readAndroidHandledAlarmItem() async {
    final id = await AndroidAlarmBridge.takeHandledItemId();
    if (id != null && id.isNotEmpty) {
      await _openNotification(id);
    }
  }

  void _restartReminders(Bootstrap boot) {
    _reminders?.dispose();
    final notifications = widget.notifications;
    _reminders = notifications == null
        ? null
        : ReminderCoordinator(
            db: boot.db,
            notifications: notifications,
            capacity: widget.notificationCapacity,
            policyProvider: () => _cachedPolicy ?? _policyStore?.read(),
            alarmBridge: AndroidAlarmBridge.asBridge(),
          );
    final reminders = _reminders;
    if (reminders != null) unawaited(reminders.start());
  }

  void _mountSync(Bootstrap boot, Directory directory) {
    _lifecycleDrain = null;
    final reconciliation = SyncReconciliation(reminders: _reminders, onChanged: () {
      if (mounted && !_restoring && !_quitting && identical(boot, _currentBoot)) {
        setState(() => _syncRevision++);
        unawaited(widget.windows?.notifyDataChanged() ?? Future<void>.value());
      }
    });
    _syncReconciliation = reconciliation;
    final root = Directory('${directory.path}/sync-vault');
    _sync = widget.syncFactory?.call(boot.db, root, reconciliation.afterRemoteChange) ??
        AppSyncService(db: boot.db, root: root, secrets: const SecureSecretStore(),
            onCommittedChange: reconciliation.afterRemoteChange);
    unawaited(_sync!.startAutomatic());
  }

  Future<void> _drainSync() {
    _autoBackupTimer?.cancel();
    _autoBackupTimer = null;
    final pending = _lifecycleDrain;
    if (pending != null) return pending;
    final completion = Completer<void>();
    _lifecycleDrain = completion.future;
    final sync = _sync, reconciliation = _syncReconciliation, reminders = _reminders;
    () async {
      await sync?.stop();
      await reconciliation?.pause();
      await reminders?.pause();
      if (identical(sync, _sync)) { _sync = null; sync?.dispose(); }
      if (identical(reconciliation, _syncReconciliation)) _syncReconciliation = null;
    }().then(completion.complete, onError: (Object error, StackTrace stack) {
      if (identical(_lifecycleDrain, completion.future)) _lifecycleDrain = null;
      completion.completeError(error, stack);
    });
    return completion.future;
  }

  void _scheduleWidgetSync() {
    if (!Platform.isAndroid || _restoring || _quitting) return;
    _widgetSyncTimer?.cancel();
    _widgetSyncTimer = Timer(const Duration(milliseconds: 500), () {
      final boot = _currentBoot;
      if (mounted && boot != null && !_restoring && !_quitting) {
        unawaited(const MobileWidgetService().syncBoardWidget(boot.db));
      }
    });
  }

  Future<SnapshotMergeResult> _mergeSnapshot(File source) async {
    final boot = _currentBoot;
    if (!mounted || _restoring || _quitting || boot == null || widget._stickyNoteId != null) {
      throw StateError('应用忙碌或正在退出，无法开始合并');
    }
    SnapshotService.validate(source);
    final target = boot.db.raw.select('PRAGMA database_list').first['file'] as String;
    if (FileSystemEntity.identicalSync(source.path, target)) {
      throw StateError('请选择独立快照，不能使用当前数据库作为合并源');
    }
    if (_hasEditingPage()) throw StateError('请先保存并关闭编辑页面，再执行合并恢复');
    setState(() => _restoring = true);
    try {
      final result = await SnapshotMergeService(boot.db).mergeFrom(source);
      if (mounted && identical(boot, _currentBoot)) {
        setState(() => _syncRevision++);
        unawaited(_reminders?.reconcile() ?? Future<void>.value());
        _sync?.requestSync();
        _scheduleWidgetSync();
        unawaited(widget.windows?.notifyDataChanged() ?? Future<void>.value());
        _notice(
          '合并恢复完成：新增便签 ${result.notesAdded}、恢复便签 ${result.notesRestored}、'
          '新增事项 ${result.itemsAdded}、恢复事项 ${result.itemsRestored}',
        );
      }
      return result;
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _restoreSnapshot(File source) async {
    _autoBackupTimer?.cancel();
    _autoBackupTimer = null;
    if (!mounted || _restoring || _quitting || _currentBoot == null || widget._stickyNoteId != null) {
      throw StateError('应用忙碌或正在退出，无法开始恢复');
    }
    SnapshotService.validate(source);
    final target = _currentBoot!.db.raw.select('PRAGMA database_list').first['file'] as String;
    if (FileSystemEntity.identicalSync(source.path, target)) {
      throw StateError('请选择独立快照，不能使用当前数据库作为恢复源');
    }
    if (_hasEditingPage()) throw StateError('请先保存并关闭编辑页面，再恢复本机快照');
    setState(() => _restoring = true);
    widget.windows?.pauseStickyOpening(true);
    try {
      final otherWindows = await widget.windows?.otherWindowIds()
          .timeout(const Duration(seconds: 5)) ?? const <String>[];
      if (otherWindows.isNotEmpty) throw StateError('请先保存并关闭所有便签窗口，再恢复');
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) throw StateError('应用已关闭，恢复已中止');
      final protection = await _replaceDatabase(source);
      if (mounted) {
        _scheduleWidgetSync();
        _navigator.currentState?.popUntil((route) => route.isFirst);
        WidgetsBinding.instance.addPostFrameCallback((_) =>
            _notice('已恢复本机快照；原数据保护副本：${protection.path}'));
      }
    } catch (error) {
      if (_currentBoot == null) _fatalDatabaseError = error;
      rethrow;
    } finally {
      widget.windows?.pauseStickyOpening(false);
      if (!mounted) {
        await _drainSync();
        _currentBoot?.dispose(); _currentBoot = null;
      }
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<File> _replaceDatabase(File source) async {
    final old = _currentBoot!;
    final path = old.db.raw.select('PRAGMA database_list').first['file'] as String;
    RestoreSession? session;
    Bootstrap? candidate;
    var closed = false;
    try {
      await _drainSync();
      await _reminders?.pause();
      final protection = await SnapshotService(old.db).createManual(
          Directory.fromUri(File(path).parent.uri.resolve('snapshots')));
      final ids = old.db.raw.select('SELECT notification_id FROM notification_plans');
      final notifications = widget.notifications;
      if (ids.isNotEmpty && notifications == null) throw StateError('无法撤销旧提醒，请先恢复通知功能');
      for (final row in ids) { await notifications!.cancel(row['notification_id'] as int); }
      await AndroidAlarmBridge.cancelAllAlarms();
      if (!mounted) throw StateError('应用已关闭，恢复已中止');
      old.dispose(); closed = true; _currentBoot = null;
      session = await RestoreSession.prepare(source, targetPath: path);
      if (!mounted) throw StateError('应用已关闭，恢复已中止');
      await session.apply();
      candidate = await Bootstrap.run(dbPath: path, recoverPendingRestore: false);
      for (final row in candidate.db.raw.select('SELECT id FROM notes')) {
        candidate.notes.byId(row['id'] as String);
      }
      final reminders = ReminderRepository(candidate.db);
      for (final row in candidate.db.raw.select('SELECT id FROM items')) {
        final id = row['id'] as String;
        candidate.items.byId(id); reminders.forItem(id);
      }
      candidate.tags.all(); ActivityRepository(candidate.db).recent(limit: -1);
      NotificationPlanRepository(candidate.db).active();
      if (!mounted) throw StateError('应用已关闭，恢复已中止');
      await session.commit();
      _currentBoot = candidate; candidate = null;
      return protection.file;
    } catch (_) {
      candidate?.dispose();
      if (closed) {
        await session?.rollback();
        if (mounted) _currentBoot = await Bootstrap.run(dbPath: path);
      }
      rethrow;
    } finally {
      if (!mounted) {
        _currentBoot?.dispose(); _currentBoot = null;
        _reminders?.dispose(); _reminders = null;
      } else if (closed) {
        final current = _currentBoot;
        if (current != null) {
          _restartReminders(current);
          _mountSync(current, Directory(File(path).parent.path));
        }
        else { _reminders?.dispose(); _reminders = null; }
      } else {
        final reminders = _reminders;
        if (reminders != null) unawaited(reminders.start());
        if (_sync == null && _currentBoot != null) {
          _mountSync(_currentBoot!, Directory(File(path).parent.path));
        }
      }
    }
  }

  bool _hasEditingPage() {
    var found = false;
    void inspect(Element element) {
      if (element.widget is NoteEditor || element.widget is QuickCapturePage ||
          element.widget is ItemEditorPage || element.widget is SyncPairingPage) {
        found = true;
        return;
      }
      if (!found) element.visitChildElements(inspect);
    }
    final root = _navigator.currentContext;
    if (root is Element) inspect(root);
    return found;
  }

  void _notice(String text) {
    if (!mounted) return;
    _messenger.currentState?.hideCurrentSnackBar();
    _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openNotification(String id) async {
    try {
      final boot = _currentBoot ?? await _boot;
      if (!mounted || _restoring || id.isEmpty || !identical(boot, _currentBoot)) return;
      final navigator = _navigator.currentState;
      if (navigator == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_openNotification(id));
        });
        return;
      }
      await widget.windows?.showMain();
      if (!mounted || _restoring || !identical(boot, _currentBoot)) return;
      if (navigator.canPop()) {
        _notice('请先保存或关闭当前页面，再打开提醒');
        return;
      }
      if (id == '@today') {
        unawaited(navigator.push<void>(MaterialPageRoute(builder: (_) =>
          Scaffold(appBar: AppBar(title: const Text('今日')),
            body: const TodayPage()))));
        return;
      }
      final item = boot.items.byId(id);
      final note = item?.noteId == null ? null : boot.notes.byId(item!.noteId!);
      if (item == null || !item.isOpen ||
          (item.noteId != null && (note == null || note.deletedAt != null))) {
        _notice('事项已完成或删除');
        return;
      }
      if (note != null) {
        unawaited(navigator.push<void>(MaterialPageRoute(
          builder: (_) => NoteDetailPage(noteId: note.id))));
      }
      final editor = MaterialPageRoute<bool>(builder: (_) => ItemEditorPage(itemId: item.id));
      if (await navigator.push(editor) != true) return;
      // 等编辑页退出，避免附件面板刷新已删除的事项。
      await editor.completed;
      if (mounted && !_restoring && identical(boot, _currentBoot)) {
        setState(() => _syncRevision++);
      }
    } catch (e) {
      _notice('打开提醒失败：$e');
    }
  }

  static const _gatewayChannel = MethodChannel('seqpoint/gateway');
  bool get _desktopInvites => widget._stickyNoteId == null && (Platform.isMacOS || Platform.isWindows);
  Future<void> _takeDesktopInvite() async {
    final nav = _navigator.currentState;
    if (!mounted || _restoring || _quitting || nav == null || _sync == null) return;
    try {
      final pending = await _gatewayChannel.invokeMethod<bool>('take');
      if (pending != true || !nav.mounted) return;
      if (_hasSyncSettingsPage()) return;
      String? prefill;
      try {
        final clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
        if (clip != null && clip.isNotEmpty &&
            (DeviceJoinLink.looksLike(clip) || HostedInvite.parse(clip).gateway)) {
          prefill = clip;
        }
      } catch (_) {}
      if (!nav.mounted) return;
      unawaited(nav.push<void>(MaterialPageRoute(
        builder: (_) => SyncSettingsPage(initialLink: prefill ?? ''),
      )));
    } on MissingPluginException { return; }
  }

  bool _hasSyncSettingsPage() {
    var found = false;
    void inspect(Element element) {
      if (element.widget is SyncSettingsPage) {
        found = true;
        return;
      }
      if (!found) element.visitChildElements(inspect);
    }
    final root = _navigator.currentContext;
    if (root is Element) inspect(root);
    return found;
  }

  void _bindDataChanges() {
    unawaited(_dataChanges?.cancel());
    _dataChanges = widget.windows?.dataChanges.listen((_) {
      if (!mounted || _restoring || _quitting || _currentBoot == null) return;
      setState(() => _syncRevision++);
      _scheduleWidgetSync();
      if (widget._stickyNoteId == null) _sync?.requestSync();
    });
  }

  @override
  void initState() {
    super.initState();
    _bindDataChanges();
    if (widget._stickyNoteId != null) {
      final binding = WidgetsBinding.instance;
      // Keep the loading scaffold off screen. FutureBuilder also paints database errors.
      binding.deferFirstFrame();
      _boot.whenComplete(binding.allowFirstFrame).ignore();
    }
    WidgetsBinding.instance.addObserver(this);
    if (_desktopInvites) {
      _gatewayChannel.setMethodCallHandler((call) async {
        if (call.method == 'open') await _takeDesktopInvite();
      });
    }
  }

  @override
  void didUpdateWidget(SeqApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.windows != widget.windows) _bindDataChanges();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_restoring) {
      unawaited(_sync?.resumeAutomatic()??Future<void>.value());
      final reminders = _reminders;
      if (reminders != null) unawaited(reminders.reconcile());
    }
    if((Platform.isAndroid || Platform.isIOS) &&
        (state==AppLifecycleState.paused || state==AppLifecycleState.hidden)) {
      _sync?.suspendAutomatic();
      final boot = _currentBoot;
      if (Platform.isAndroid && boot != null && !_restoring && !_quitting) {
        unawaited(const MobileWidgetService().syncBoardWidget(boot.db));
      }
    }
  }

  @override
  void dispose() {
    _autoBackupTimer?.cancel();
    _autoBackupTimer = null;
    _widgetSyncTimer?.cancel();
    _widgetSyncTimer = null;
    if (_policyListener != null) {
      ReminderPolicyStore.changes.removeListener(_policyListener!);
      _policyListener = null;
    }
    unawaited(_sharedTexts?.cancel());
    unawaited(_sharedImages?.cancel());
    unawaited(_shareIntake?.dispose());
    _shareIntake = null;
    if (_desktopInvites) _gatewayChannel.setMethodCallHandler(null);
    if (Platform.isAndroid) AndroidAlarmBridge.setHandledItemListener(null);
    WidgetsBinding.instance.removeObserver(this);
    final boot = _currentBoot, restoring = _restoring;
    final draining = _drainSync();
    _reminders?.dispose();
    _reminders = null;
    unawaited(_responses?.cancel());
    unawaited(_dataChanges?.cancel());
    if (!restoring) _currentBoot = null;
    unawaited(draining.then((_) {
      if (!restoring) boot?.dispose();
    }, onError: (Object _, StackTrace stack) {
      FlutterError.reportError(FlutterErrorDetails(
          exception: StateError('同步尚未排空，保留数据库连接'), stack: stack));
    }));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorKey: _navigator,
      scaffoldMessengerKey: _messenger,
      title: widget.title,
      debugShowCheckedModeBanner: false,
      theme: seqLightTheme(),
      darkTheme: seqDarkTheme(),
      // 新界面的深色稿还没出，先固定浅色，避免浅色卡片落在深色底上。
      themeMode: ThemeMode.light,
      routes: {'/': (_) => _home()},
      onGenerateInitialRoutes: (name) => [
        MaterialPageRoute<void>(settings: const RouteSettings(name: '/'), builder: (_) => _home()),
        if (_hostedRoute(RouteSettings(name: name)) case final route?) route,
      ],
      onGenerateRoute: _hostedRoute,
      onUnknownRoute: (settings) {
        final nav = _navigator.currentState;
        if (nav != null && nav.canPop()) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _notice('当前无法打开该链接：${settings.name ?? ''}'),
          );
          return PageRouteBuilder<void>(
            opaque: false,
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (ctx, _, _) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
              });
              return const SizedBox.shrink();
            },
          );
        }
        return MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/'),
          builder: (_) => _home(),
        );
      },
      builder: (context, child) => FutureBuilder<Bootstrap>(
        future: _boot,
        builder: (context, snapshot) {
          if (_fatalDatabaseError != null) {
            return _StartupError(error: _fatalDatabaseError!);
          }
          if (snapshot.hasError) {
            return _StartupError(error: snapshot.error!);
          }
          final boot = _currentBoot ?? snapshot.data;
          if (boot == null) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          return AppScope(
            database: boot.db,
            sync: widget._stickyNoteId == null ? _sync : null,
            syncRevision: _syncRevision,
            beforeQuit: widget._stickyNoteId == null ? _drainSync : null,
            restoring: _restoring,
            restoreSnapshot: widget._stickyNoteId == null ? _restoreSnapshot : null,
            mergeSnapshot: widget._stickyNoteId == null ? _mergeSnapshot : null,
            onQuittingChanged: (value) => _quitting = value,
            noteService: boot.noteService,
            notes: boot.notes,
            items: boot.items,
            tags: boot.tags,
            search: boot.search,
            windows: widget.windows,
            reminders: _reminders,
            notificationError: widget.notificationError,
            child: AbsorbPointer(absorbing: _restoring,
                child: ExcludeFocus(excluding: _restoring, child: child!)),
          );
        },
      ),
    );
  }

  Route<void>? _hostedRoute(RouteSettings settings) {
    const origin = String.fromEnvironment('HOSTED_ORIGIN');
    var name = settings.name ?? '';
    if (SeqApp.isCaptureDeepLink(name)) {
      if (_hasEditingPage()) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _notice('请先保存并关闭当前编辑内容'),
        );
        return null;
      }
      return MaterialPageRoute<void>(builder: (_) => const QuickCapturePage());
    }
    if (name == '/paste' || name == 'seqpoint-gateway://open/paste') {
      return MaterialPageRoute<void>(builder: (_) => const SyncSettingsPage());
    }
    if (name.length > 4096) return null;
    // Flutter removes the authority from warm link events. The gateway sends
    // an opaque base64url payload so its fragment survives that conversion.
    final route = Uri.tryParse(name);
    final payload = route?.queryParameters['open'];
    if (route?.path == '/invite' && payload != null) {
      try {
        final link = utf8.decode(base64Url.decode(base64Url.normalize(payload)));
        if (!DeviceJoinLink.looksLike(link) && !HostedInvite.parse(link).gateway) return null;
        return MaterialPageRoute<void>(builder: (_) => SyncSettingsPage(initialLink: link));
      } on FormatException { return null; }
    }
    if (origin.isEmpty) return null;
    if (name.startsWith('$origin/invite#') || name.startsWith('$origin/join#')) {
      name = name.substring(origin.length);
    }
    if (!name.startsWith('/invite#') && !name.startsWith('/join#')) return null;
    return MaterialPageRoute<void>(builder: (_) => SyncSettingsPage(initialLink: '$origin$name'));
  }

  Widget _home() {
    final stickyId = widget._stickyNoteId;
    if (stickyId != null) {
      return StickyWindow(noteId: stickyId, onClose: widget.onClose);
    }
    return isDesktop
        ? DesktopShell(hotkeys: widget.hotkeys, tray: widget.tray)
        : const MobileShell();
  }
}

/// 启动失败时如实说明，不静默退化。
class _StartupError extends StatelessWidget {
  const _StartupError({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('序点没能启动', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text('$error', style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}
