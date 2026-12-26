package com.seqpoint.seqpoint_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.PowerManager

/**
 * 强闹钟到点广播接收器。
 *
 * Android 10+/14+ 会拦截后台直接 startActivity（BAL 限制）；
 * 此处获取短暂 WakeLock 并发布 CATEGORY_ALARM + setFullScreenIntent 的高优先级通知，
 * 确保锁屏与后台状态下均能亮屏拉起 [AlarmRingingActivity]。
 */
class AlarmReceiver : BroadcastReceiver() {
    companion object {
        // 新建静音渠道交由 AlarmRingingActivity 统一控制铃声与震动，避免双音轨重叠。
        private const val CHANNEL_ID = "seqpoint_strong_alarm_silent_v2"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra(AlarmScheduler.EXTRA_ALARM_ID, 0)
        val itemId = intent.getStringExtra(AlarmScheduler.EXTRA_ITEM_ID) ?: ""
        val title = intent.getStringExtra(AlarmScheduler.EXTRA_TITLE) ?: "序点提醒"
        if (id != 0) AlarmScheduler.removePersisted(context, id)

        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val wakeLock = pm.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "seqpoint:alarm_receiver",
        )
        wakeLock.acquire(10_000L)
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "序点强闹钟",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "重要事项锁屏强闹钟提醒"
                    enableVibration(false)
                    setBypassDnd(true)
                    setSound(null, null)
                }
                nm.createNotificationChannel(channel)
            }

            val ringIntent = Intent(context, AlarmRingingActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(AlarmScheduler.EXTRA_ALARM_ID, id)
                putExtra(AlarmScheduler.EXTRA_ITEM_ID, itemId)
                putExtra(AlarmScheduler.EXTRA_TITLE, title)
            }
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val fullScreenPending = PendingIntent.getActivity(
                context,
                if (id != 0) id else 991002,
                ringIntent,
                pendingFlags,
            )

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val notification = builder
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle(title)
                .setContentText("序点强提醒：点击处理或延后")
                .setCategory(Notification.CATEGORY_ALARM)
                .setPriority(Notification.PRIORITY_MAX)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setFullScreenIntent(fullScreenPending, true)
                .setContentIntent(fullScreenPending)
                .build()

            nm.notify(if (id != 0) id else 991002, notification)
        } finally {
            if (wakeLock.isHeld) wakeLock.release()
        }
    }
}
