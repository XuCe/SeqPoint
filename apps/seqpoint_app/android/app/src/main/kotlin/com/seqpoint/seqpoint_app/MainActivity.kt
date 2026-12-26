package com.seqpoint.seqpoint_app

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL_ALARM = "seqpoint/android_alarm"
        const val EXTRA_HANDLED_ITEM_ID = "extra_alarm_item_id"
    }

    private var alarmChannel: MethodChannel? = null
    private var pendingHandledItemId: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureHandledItem(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureHandledItem(intent)
        // 不提前清空 pendingHandledItemId，等待 Dart 端通过 takeHandledItemId() 确认消费。
        pendingHandledItemId?.let { id ->
            alarmChannel?.invokeMethod("onAlarmItemHandled", id)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_ALARM)
        alarmChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleAlarm" -> {
                    val id = (call.argument<Number>("id") ?: 0).toInt()
                    val itemId = call.argument<String>("itemId") ?: ""
                    val title = call.argument<String>("title") ?: "序点提醒"
                    val fireAt = (call.argument<Number>("fireAtEpochMs") ?: 0L).toLong()
                    AlarmScheduler.schedule(this, id, itemId, title, fireAt)
                    result.success(null)
                }
                "cancelAlarm" -> {
                    val id = (call.argument<Number>("id") ?: 0).toInt()
                    AlarmScheduler.cancel(this, id)
                    result.success(null)
                }
                "cancelAlarmsForItem" -> {
                    val itemId = call.argument<String>("itemId") ?: ""
                    AlarmScheduler.cancelByItemId(this, itemId)
                    result.success(null)
                }
                "cancelAll" -> {
                    AlarmScheduler.cancelAll(this)
                    result.success(null)
                }
                "getRomDiagnostics" -> result.success(RomDiagnostics.inspect(this))
                "takeHandledItemId" -> {
                    val id = pendingHandledItemId
                    pendingHandledItemId = null
                    result.success(id)
                }
                "openExactAlarmSettings" -> {
                    RomDiagnostics.openExactAlarmSettings(this)
                    result.success(null)
                }
                "openFullScreenIntentSettings" -> {
                    RomDiagnostics.openFullScreenIntentSettings(this)
                    result.success(null)
                }
                "openBatterySettings" -> {
                    RomDiagnostics.openBatterySettings(this)
                    result.success(null)
                }
                "openAutostartSettings" -> {
                    RomDiagnostics.openAutostartSettings(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun captureHandledItem(intent: Intent?) {
        val id = intent?.getStringExtra(EXTRA_HANDLED_ITEM_ID)
        if (!id.isNullOrEmpty()) {
            pendingHandledItemId = id
        }
    }
}
