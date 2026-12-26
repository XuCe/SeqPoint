import 'dart:io';

import 'package:flutter/services.dart';

/// 强闹钟桥接抽象：隔离平台 MethodChannel，便于单元测试注入假实现。
typedef AlarmBridge = ({
  Future<void> Function(int id, String itemId, String title, DateTime fireAt)
      schedule,
  Future<void> Function(int id) cancel,
  Future<void> Function(String itemId)? cancelForItem,
});

/// 国产 ROM 权限与保活诊断信息。
class RomDiagnosticsInfo {
  const RomDiagnosticsInfo({
    required this.manufacturer,
    required this.brand,
    required this.romLabel,
    required this.canExactAlarm,
    required this.canFullScreenIntent,
    required this.ignoringBatteryOptimizations,
  });

  final String manufacturer;
  final String brand;
  final String romLabel;
  final bool canExactAlarm;
  final bool canFullScreenIntent;
  final bool ignoringBatteryOptimizations;

  factory RomDiagnosticsInfo.fromMap(Map<Object?, Object?> map) =>
      RomDiagnosticsInfo(
        manufacturer: '${map['manufacturer'] ?? ''}',
        brand: '${map['brand'] ?? ''}',
        romLabel: '${map['romLabel'] ?? 'Android'}',
        canExactAlarm: map['canExactAlarm'] == true,
        canFullScreenIntent: map['canFullScreenIntent'] == true,
        ignoringBatteryOptimizations:
            map['ignoringBatteryOptimizations'] == true,
      );
}

/// Android 原生锁屏强闹钟与 ROM 权限诊断通道封装。
class AndroidAlarmBridge {
  const AndroidAlarmBridge._();

  static const MethodChannel _channel = MethodChannel('seqpoint/android_alarm');

  static bool get supported => Platform.isAndroid;

  static AlarmBridge? asBridge() {
    if (!supported) return null;
    return (
      schedule: scheduleAlarm,
      cancel: cancelAlarm,
      cancelForItem: cancelAlarmsForItem,
    );
  }

  static Future<void> cancelAlarmsForItem(String itemId) async {
    if (!supported || itemId.isEmpty) return;
    await _channel.invokeMethod<void>('cancelAlarmsForItem', <String, Object?>{
      'itemId': itemId,
    });
  }

  static Future<void> scheduleAlarm(
    int id,
    String itemId,
    String title,
    DateTime fireAt,
  ) async {
    if (!supported) return;
    await _channel.invokeMethod<void>('scheduleAlarm', <String, Object?>{
      'id': id,
      'itemId': itemId,
      'title': title,
      'fireAtEpochMs': fireAt.toUtc().millisecondsSinceEpoch,
    });
  }

  static Future<void> cancelAlarm(int id) async {
    if (!supported) return;
    await _channel.invokeMethod<void>('cancelAlarm', <String, Object?>{
      'id': id,
    });
  }

  /// 取消并清空全部已注册的原生强闹钟（如整库快照恢复前）。
  static Future<void> cancelAllAlarms() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('cancelAll');
    } on MissingPluginException {
      return;
    }
  }

  static Future<RomDiagnosticsInfo?> getRomDiagnostics() async {
    if (!supported) return null;
    try {
      final raw =
          await _channel.invokeMethod<Map<Object?, Object?>>('getRomDiagnostics');
      return raw == null ? null : RomDiagnosticsInfo.fromMap(raw);
    } on MissingPluginException {
      return null;
    }
  }

  static Future<String?> takeHandledItemId() async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<String>('takeHandledItemId');
    } on MissingPluginException {
      return null;
    }
  }

  static void setHandledItemListener(void Function(String itemId)? listener) {
    if (!supported) return;
    if (listener == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onAlarmItemHandled' && call.arguments is String) {
        listener(call.arguments as String);
      }
    });
  }

  static Future<void> openExactAlarmSettings() async {
    if (!supported) return;
    await _channel.invokeMethod<void>('openExactAlarmSettings');
  }

  static Future<void> openFullScreenIntentSettings() async {
    if (!supported) return;
    await _channel.invokeMethod<void>('openFullScreenIntentSettings');
  }

  static Future<void> openBatterySettings() async {
    if (!supported) return;
    await _channel.invokeMethod<void>('openBatterySettings');
  }

  static Future<void> openAutostartSettings() async {
    if (!supported) return;
    await _channel.invokeMethod<void>('openAutostartSettings');
  }
}
