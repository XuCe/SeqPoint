package com.seqpoint.seqpoint_app

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

/**
 * 基于 AlarmManager.setAlarmClock 的锁屏强闹钟调度器。
 *
 * 将待触发闹钟持久化到 SharedPreferences，供开机/覆盖升级后 [AlarmBootReceiver] 自动重排。
 */
object AlarmScheduler {
    private const val PREFS_NAME = "seqpoint_strong_alarms"
    private const val KEY_ITEMS = "pending_alarms"
    const val EXTRA_ALARM_ID = "alarm_id"
    const val EXTRA_ITEM_ID = "alarm_item_id"
    const val EXTRA_TITLE = "alarm_title"

    @Synchronized
    fun schedule(
        context: Context,
        id: Int,
        itemId: String,
        title: String,
        fireAtEpochMs: Long,
    ) {
        scheduleAlarmOnly(context, id, itemId, title, fireAtEpochMs)
        persist(context, id, itemId, title, fireAtEpochMs)
    }

    /** 仅向系统 AlarmManager 注册闹钟而不改写持久化集合，供 [rescheduleAll] 复用。 */
    private fun scheduleAlarmOnly(
        context: Context,
        id: Int,
        itemId: String,
        title: String,
        fireAtEpochMs: Long,
    ) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val triggerIntent = Intent(context, AlarmReceiver::class.java).apply {
            putExtra(EXTRA_ALARM_ID, id)
            putExtra(EXTRA_ITEM_ID, itemId)
            putExtra(EXTRA_TITLE, title)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pending = PendingIntent.getBroadcast(context, id, triggerIntent, flags)

        val showIntent = Intent(context, MainActivity::class.java).apply {
            this.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val showPending = PendingIntent.getActivity(context, id, showIntent, flags)
        val info = AlarmManager.AlarmClockInfo(fireAtEpochMs, showPending)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !manager.canScheduleExactAlarms()) {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, fireAtEpochMs, pending)
        } else {
            try {
                manager.setAlarmClock(info, pending)
            } catch (_: SecurityException) {
                // 用户刚在系统设置撤回精确闹钟权限时降级，避免调度器崩溃。
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, fireAtEpochMs, pending)
            }
        }
    }

    @Synchronized
    fun cancel(context: Context, id: Int) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val triggerIntent = Intent(context, AlarmReceiver::class.java)
        val flags = PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        val pending = PendingIntent.getBroadcast(context, id, triggerIntent, flags)
        if (pending != null) {
            manager.cancel(pending)
            pending.cancel()
        }
        removePersisted(context, id)
    }

    /** 取消并清空全部已持久化的原生强闹钟（例如恢复整库快照前）。 */
    @Synchronized
    fun cancelAll(context: Context) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val list = loadPersisted(context)
        val triggerIntent = Intent(context, AlarmReceiver::class.java)
        val flags = PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        for (i in 0 until list.length()) {
            val obj = list.optJSONObject(i) ?: continue
            val id = obj.optInt("id")
            val pending = PendingIntent.getBroadcast(context, id, triggerIntent, flags)
            if (pending != null) {
                manager.cancel(pending)
                pending.cancel()
            }
        }
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_ITEMS)
            .apply()
    }

    /** 按 itemId 取消该事项相关的全部强闹钟（含锁屏页「10 分钟后再响」重排项）。 */
    @Synchronized
    fun cancelByItemId(context: Context, itemId: String) {
        if (itemId.isEmpty()) return
        val list = loadPersisted(context)
        for (i in 0 until list.length()) {
            val obj = list.optJSONObject(i) ?: continue
            if (obj.optString("itemId") == itemId) {
                cancel(context, obj.optInt("id"))
            }
        }
    }

    @Synchronized
    fun rescheduleAll(context: Context) {
        val now = System.currentTimeMillis()
        val list = loadPersisted(context)
        val remaining = JSONArray()
        for (i in 0 until list.length()) {
            val obj = list.optJSONObject(i) ?: continue
            val id = obj.optInt("id")
            val itemId = obj.optString("itemId")
            val title = obj.optString("title")
            val fireAt = obj.optLong("fireAt")
            if (fireAt > now) {
                scheduleAlarmOnly(context, id, itemId, title, fireAt)
                remaining.put(obj)
            }
        }
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ITEMS, remaining.toString())
            .apply()
    }

    @Synchronized
    fun removePersisted(context: Context, id: Int) {
        val list = loadPersisted(context)
        val next = JSONArray()
        for (i in 0 until list.length()) {
            val obj = list.optJSONObject(i) ?: continue
            if (obj.optInt("id") != id) next.put(obj)
        }
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ITEMS, next.toString())
            .apply()
    }

    private fun persist(
        context: Context,
        id: Int,
        itemId: String,
        title: String,
        fireAt: Long,
    ) {
        val list = loadPersisted(context)
        val next = JSONArray()
        for (i in 0 until list.length()) {
            val obj = list.optJSONObject(i) ?: continue
            if (obj.optInt("id") != id) next.put(obj)
        }
        next.put(
            JSONObject().apply {
                put("id", id)
                put("itemId", itemId)
                put("title", title)
                put("fireAt", fireAt)
            },
        )
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ITEMS, next.toString())
            .apply()
    }

    private fun loadPersisted(context: Context): JSONArray {
        val raw = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_ITEMS, null) ?: return JSONArray()
        return try {
            JSONArray(raw)
        } catch (_: Exception) {
            JSONArray()
        }
    }
}
