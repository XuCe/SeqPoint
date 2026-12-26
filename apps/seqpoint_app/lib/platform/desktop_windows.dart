import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:seqpoint_platform/seqpoint_platform.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面窗口管理。
///
/// desktop_multi_window 只负责"开一个新引擎窗口"并传递参数字符串；
/// 尺寸、标题、置顶都由子窗口在自己的进程里用 window_manager 设置。
/// 因此本类的职责是：创建窗口 + 记忆位置，以及主窗口显隐。
class DesktopWindowService implements WindowService {
  DesktopWindowService({this.childWindow = false});
  final bool childWindow;

  static const _framePrefix = 'sticky.frame.';

  /// noteId → 已打开的窗口 id。避免同一便签开出多个窗口。
  static final _openWindows = <String, WindowController>{};
  static final _dataChanges = StreamController<void>.broadcast();
  static const _host = WindowMethodChannel('seqpoint.sticky.host', mode: ChannelMode.unidirectional);
  static Future<void>? _frameWrites;
  static bool _hostsChildren = false;
  static String? _currentWindowId;

  @override
  Stream<void> get dataChanges => _dataChanges.stream;

  /// 由子窗口消息处理器在收到主窗口广播时调用。
  void emitLocalDataChanged() {
    if (!_dataChanges.isClosed) _dataChanges.add(null);
  }

  Future<String?> _resolveCurrentWindowId() async {
    if (_currentWindowId != null) return _currentWindowId;
    try {
      return _currentWindowId = (await WindowController.fromCurrentEngine()).windowId;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> notifyDataChanged() async {
    if (childWindow) {
      try {
        final sourceId = await _resolveCurrentWindowId();
        await _host.invokeMethod<void>('dataChanged', {'sourceWindowId': sourceId});
      } on WindowChannelException {
        // 子窗口通道已销毁时忽略。
      } on MissingPluginException {
        // 测试或无多窗口插件环境忽略。
      } on PlatformException {
        // 主窗口通道不可用时忽略。
      }
      return;
    }
    await _broadcastDataChanged();
  }

  Future<void> _broadcastDataChanged({String? excludeWindowId}) async {
    List<WindowController> all;
    try {
      all = await WindowController.getAll();
    } on Object {
      return;
    }
    final selfId = await _resolveCurrentWindowId();
    for (final window in all) {
      if (window.windowId == selfId || window.windowId == excludeWindowId) continue;
      unawaited(_notifyWindow(window));
    }
  }

  Future<void> _notifyWindow(WindowController window) async {
    try {
      await window.invokeMethod<void>('data_changed').timeout(const Duration(seconds: 2));
    } on Object {
      // 子窗口已关闭或通道不可达时忽略。
    }
  }

  Future<void> listenForStickyWindows() async {
    await _host.setMethodCallHandler((call) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'open':
          final noteId = args['noteId'] as String;
          final frame = WindowFrame.fromJson((args['frame'] as Map?)?.cast<String, Object?>());
          return openSticky(noteId, frame: frame);
        case 'saveFrame':
          final noteId = args['noteId'] as String;
          final frame = WindowFrame.fromJson((args['frame'] as Map?)?.cast<String, Object?>());
          await saveFrame(noteId, frame!);
          return null;
        case 'dataChanged':
          emitLocalDataChanged();
          unawaited(_broadcastDataChanged(excludeWindowId: args['sourceWindowId'] as String?));
          return null;
        default:
          throw UnsupportedError(call.method);
      }
    });
    _hostsChildren = true;
  }

  static bool _openingPaused = false;
  static final _pendingOpenings = <String, Future<String>>{};

  @override
  void pauseStickyOpening(bool paused) {
    _openingPaused = paused;
  }

  @override
  Future<List<String>> otherWindowIds() async {
    if (!_openingPaused) throw StateError('须先暂停开窗再检查恢复条件');
    await Future.wait(List.of(_pendingOpenings.values)).timeout(const Duration(seconds: 5));
    final current = await WindowController.fromCurrentEngine();
    final all = await WindowController.getAll();
    return all.where((w) => w.windowId != current.windowId)
        .map((w) => w.windowId).toList();
  }

  @override
  Future<String> openSticky(String noteId, {WindowFrame? frame}) {
    if (_openingPaused) return Future.error(StateError('正在恢复，暂不能打开便签窗'));
    if (childWindow) {
      return _host.invokeMethod<String>('open',
          {'noteId': noteId, 'frame': frame?.toJson()}).then((id) => id!);
    }
    return _pendingOpenings.putIfAbsent(noteId, () =>
        _openSticky(noteId, frame: frame).whenComplete(() { _pendingOpenings.remove(noteId); }));
  }

  Future<String> _openSticky(String noteId, {WindowFrame? frame}) async {
    final live = await WindowController.getAll();
    if (_openingPaused) throw StateError('正在恢复，开窗已中止');
    _openWindows.removeWhere((_, window) => !live.any((w) => w.windowId == window.windowId));
    var existing = _openWindows[noteId];
    if (existing == null || !live.any((w) => w.windowId == existing!.windowId)) {
      existing = live.where((w) {
        if (w.arguments.isEmpty) return false;
        try {
          final data = jsonDecode(w.arguments);
          return data is Map<String, dynamic> &&
              data['type'] == 'sticky' &&
              data['noteId'] == noteId;
        } on FormatException {
          return false;
        }
      }).firstOrNull;
    }
    if (existing != null) {
      try {
        await existing.invokeMethod<void>('activate');
      } on WindowChannelException catch (error) {
        // A new engine registers its handler before showing itself.
        if (error.code != 'CHANNEL_UNREGISTERED' && error.code != 'CHANNEL_NOT_FOUND') rethrow;
      }
      return existing.windowId;
    }

    final target = frame ?? await loadFrame(noteId) ?? _defaultFrame();
    if (_openingPaused) throw StateError('正在恢复，开窗已中止');
    final arguments = jsonEncode({'type': 'sticky', 'noteId': noteId, 'frame': target.toJson(),
      if (_hostsChildren) 'hosted': true});
    final controller = await WindowController.create(
        WindowConfiguration(arguments: arguments, hiddenAtLaunch: true));
    _openWindows[noteId] = controller;
    return controller.windowId;
  }

  @override
  Future<void> closeSticky(String windowId) async {
    _openWindows.removeWhere((_, c) => c.windowId == windowId);
    // 关闭由子窗口自己执行：主窗口这边只发个信号。
    await WindowController.fromWindowId(windowId)
        .invokeMethod<void>('close_self');
  }

  @override
  Future<void> closeAllStickies() async {
    if (!_hostsChildren && _openWindows.isEmpty) return;
    final targets = <String, WindowController>{
      for (final controller in _openWindows.values) controller.windowId: controller,
    };
    _openWindows.clear();
    String? selfId;
    try {
      selfId = (await WindowController.fromCurrentEngine()).windowId;
      for (final window in await WindowController.getAll()) {
        if (window.windowId != selfId) targets[window.windowId] = window;
      }
    } on Object {
      // 子窗口列表不可用时仍尝试关闭已记录的窗口。
    }
    if (targets.isEmpty) return;
    await Future.wait([
      for (final window in targets.values) _closeOneSticky(window),
    ]);
    if (selfId == null) return;
    final deadline = DateTime.now().add(const Duration(seconds: 1));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final remaining = (await WindowController.getAll())
            .where((window) => window.windowId != selfId);
        if (remaining.isEmpty) break;
      } on Object {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> _closeOneSticky(WindowController window) async {
    try {
      await window.invokeMethod<void>('close_self').timeout(const Duration(seconds: 1));
    } on WindowChannelException {
      // 子窗口通道已注销时视作正在关闭。
    } on TimeoutException {
      // 单个子窗口响应超时不阻塞主进程退出。
    } on MissingPluginException {
      // 插件不可用时跳过。
    } on PlatformException {
      // 平台异常不阻塞退出。
    }
  }

  @override
  Future<void> setAlwaysOnTop(bool value) =>
      windowManager.setAlwaysOnTop(value);

  @override
  Future<void> saveFrame(String noteId, WindowFrame frame) async {
    if (childWindow) {
      return _host.invokeMethod<void>('saveFrame', {'noteId': noteId, 'frame': frame.toJson()});
    }
    final previous = _frameWrites;
    final done = Completer<void>();
    _frameWrites = done.future;
    try {
      if (previous != null) await previous;
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString('$_framePrefix$noteId', jsonEncode(frame.toJson()))) {
        throw StateError('无法保存便签窗口大小');
      }
    } finally {
      if (identical(_frameWrites, done.future)) _frameWrites = null;
      done.complete();
    }
  }

  @override
  Future<WindowFrame?> loadFrame(String noteId) async {
    final pending = _frameWrites;
    if (pending != null) await pending;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_framePrefix$noteId');
    if (raw == null) return null;
    return WindowFrame.fromJson(jsonDecode(raw) as Map<String, Object?>);
  }

  @override
  Future<void> showMain() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  Future<void> hideMain() => windowManager.hide();

  @override
  Future<bool> isMainVisible() => windowManager.isVisible();

  WindowFrame _defaultFrame() =>
      const WindowFrame(x: 100, y: 64, width: 640, height: 480);
}

/// 便签子窗口在自己的进程内调用：摆好位置、设好标题、准备好关闭通道。
///
/// 子窗口有独立的 Flutter 引擎，window_manager 在那里作用于它自己。
class StickyWindowSetup {
  const StickyWindowSetup();

  /// [arguments] 是主窗口传来的 JSON 字符串。
  static ({String noteId, bool hosted, Future<void> placed})? prepare(String arguments) {
    if (arguments.isEmpty) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(arguments);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, Object?>) return null;
    final json = decoded;
    if (json['type'] != 'sticky' || json['noteId'] is! String) return null;
    final frame = WindowFrame.fromJson((json['frame'] as Map?)?.cast<String, Object?>());
    return (noteId: json['noteId'] as String, hosted: json['hosted'] == true, placed: _place(frame));
  }

  static Future<void> _place(WindowFrame? frame) async {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow();
    if (Platform.isWindows) await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    if (frame != null) {
      final visible = clampFrameToVisibleScreen(frame);
      await windowManager.setBounds(
        Rect.fromLTWH(visible.x, visible.y, visible.width, visible.height),
      );
    }
    await windowManager.setTitle('便签');
    await windowManager.setSkipTaskbar(true);
  }
}

/// 将便签窗口矩形限制在目标工作区内，避免拔掉副屏或分辨率变化后窗口落在屏外。
WindowFrame clampWindowFrameToBounds(WindowFrame frame, Rect workArea) {
  final width = frame.width.isFinite
      ? frame.width.clamp(260.0, workArea.width < 260.0 ? 260.0 : workArea.width).toDouble()
      : 640.0;
  final height = frame.height.isFinite
      ? frame.height.clamp(220.0, workArea.height < 220.0 ? 220.0 : workArea.height).toDouble()
      : 480.0;
  final maxX = workArea.right - width;
  final maxY = workArea.bottom - height;
  final x = frame.x.isFinite
      ? frame.x.clamp(workArea.left, maxX < workArea.left ? workArea.left : maxX).toDouble()
      : workArea.left + 80;
  final y = frame.y.isFinite
      ? frame.y.clamp(workArea.top, maxY < workArea.top ? workArea.top : maxY).toDouble()
      : workArea.top + 64;
  return WindowFrame(x: x, y: y, width: width, height: height);
}

/// 读取最近在线显示器的工作区（逻辑像素），把屏外坐标拉回屏幕可见区域。
WindowFrame clampFrameToVisibleScreen(WindowFrame frame) {
  if (!Platform.isWindows) return frame;
  final workArea = _windowsWorkAreaFor(frame);
  if (workArea == null || workArea.isEmpty) return frame;
  return clampWindowFrameToBounds(frame, workArea);
}

final class _WinPoint extends ffi.Struct {
  @ffi.Int32()
  external int x;
  @ffi.Int32()
  external int y;
}

final class _WinRect extends ffi.Struct {
  @ffi.Int32()
  external int left;
  @ffi.Int32()
  external int top;
  @ffi.Int32()
  external int right;
  @ffi.Int32()
  external int bottom;
}

final class _WinMonitorInfo extends ffi.Struct {
  @ffi.Uint32()
  external int cbSize;
  external _WinRect rcMonitor;
  external _WinRect rcWork;
  @ffi.Uint32()
  external int dwFlags;
}

Rect? _windowsWorkAreaFor(WindowFrame frame) {
  try {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final dpr = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
    final scale = dpr > 0 && dpr.isFinite ? dpr : 1.0;
    final kernel = ffi.DynamicLibrary.open('kernel32.dll');
    final user = ffi.DynamicLibrary.open('user32.dll');
    final alloc = kernel.lookupFunction<ffi.IntPtr Function(ffi.Uint32, ffi.UintPtr),
        int Function(int, int)>('LocalAlloc');
    final free = kernel.lookupFunction<ffi.IntPtr Function(ffi.IntPtr),
        int Function(int)>('LocalFree');
    final monitorFromPoint = user.lookupFunction<
        ffi.IntPtr Function(_WinPoint, ffi.Uint32),
        int Function(_WinPoint, int)>('MonitorFromPoint');
    final getMonitorInfo = user.lookupFunction<
        ffi.Int32 Function(ffi.IntPtr, ffi.Pointer<_WinMonitorInfo>),
        int Function(int, ffi.Pointer<_WinMonitorInfo>)>('GetMonitorInfoW');

    // 先用 MonitorFromPoint 取离中心最近的在线显示器工作区。
    final ptAddr = alloc(0x0040, ffi.sizeOf<_WinPoint>());
    final infoAddr = alloc(0x0040, ffi.sizeOf<_WinMonitorInfo>());
    if (ptAddr == 0 || infoAddr == 0) {
      if (ptAddr != 0) free(ptAddr);
      if (infoAddr != 0) free(infoAddr);
      return null;
    }
    try {
      final ptPtr = ffi.Pointer<_WinPoint>.fromAddress(ptAddr);
      ptPtr.ref.x = ((frame.x + frame.width / 2) * scale).round();
      ptPtr.ref.y = ((frame.y + frame.height / 2) * scale).round();
      // MONITOR_DEFAULTTONEAREST = 2
      final monitor = monitorFromPoint(ptPtr.ref, 2);
      if (monitor == 0) return null;
      final infoPtr = ffi.Pointer<_WinMonitorInfo>.fromAddress(infoAddr);
      infoPtr.ref.cbSize = ffi.sizeOf<_WinMonitorInfo>();
      if (getMonitorInfo(monitor, infoPtr) == 0) return null;
      // 多屏混 DPI 环境下优先读取目标显示器真实缩放比，失败回退主屏 DPI。
      var monitorScale = scale;
      final dpiAddr = alloc(0x0040, ffi.sizeOf<ffi.Uint32>() * 2);
      if (dpiAddr != 0) {
        try {
          final shcore = ffi.DynamicLibrary.open('shcore.dll');
          final getDpiForMonitor = shcore.lookupFunction<
              ffi.Int32 Function(
                ffi.IntPtr,
                ffi.Int32,
                ffi.Pointer<ffi.Uint32>,
                ffi.Pointer<ffi.Uint32>,
              ),
              int Function(
                int,
                int,
                ffi.Pointer<ffi.Uint32>,
                ffi.Pointer<ffi.Uint32>,
              )>('GetDpiForMonitor');
          final dpiX = ffi.Pointer<ffi.Uint32>.fromAddress(dpiAddr);
          final dpiY = ffi.Pointer<ffi.Uint32>.fromAddress(dpiAddr + 4);
          // MDT_EFFECTIVE_DPI = 0
          if (getDpiForMonitor(monitor, 0, dpiX, dpiY) == 0 && dpiX.value > 0) {
            monitorScale = dpiX.value / 96.0;
          }
        } on Object {
          // 旧版 Windows 无 shcore.dll 时保留主屏缩放比。
        } finally {
          free(dpiAddr);
        }
      }
      final work = infoPtr.ref.rcWork;
      return Rect.fromLTRB(
        work.left / monitorScale,
        work.top / monitorScale,
        work.right / monitorScale,
        work.bottom / monitorScale,
      );
    } finally {
      free(ptAddr);
      free(infoAddr);
    }
  } on Object {
    return null;
  }
}
