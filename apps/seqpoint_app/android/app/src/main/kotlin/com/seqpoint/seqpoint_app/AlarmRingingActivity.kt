package com.seqpoint.seqpoint_app

import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.TypedValue
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 锁屏全屏强闹钟响铃页（暖象牙纸高对比原生布局）。
 *
 * 点击「我已处理」仅通过 Intent 拉起 [MainActivity] 交由 Dart 端处理，严禁原生直写 SQLite。
 */
class AlarmRingingActivity : Activity() {
    private var ringtone: Ringtone? = null
    private var vibrator: Vibrator? = null
    private var alarmId: Int = 0
    private var itemId: String = ""
    private var alarmTitle: String = "序点提醒"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        alarmId = intent.getIntExtra(AlarmScheduler.EXTRA_ALARM_ID, 0)
        itemId = intent.getStringExtra(AlarmScheduler.EXTRA_ITEM_ID) ?: ""
        alarmTitle = intent.getStringExtra(AlarmScheduler.EXTRA_TITLE) ?: "序点提醒"

        setContentView(buildLayout())
        startAlert()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val nextAlarmId = intent.getIntExtra(AlarmScheduler.EXTRA_ALARM_ID, 0)
        if (nextAlarmId != alarmId) {
            cancelNotification()
        }
        setIntent(intent)
        stopAlert()
        alarmId = nextAlarmId
        itemId = intent.getStringExtra(AlarmScheduler.EXTRA_ITEM_ID) ?: ""
        alarmTitle = intent.getStringExtra(AlarmScheduler.EXTRA_TITLE) ?: "序点提醒"
        setContentView(buildLayout())
        startAlert()
    }

    private fun buildLayout(): LinearLayout {
        val bgPaper = Color.parseColor("#FAF7F0")
        val ink = Color.parseColor("#221E17")
        val inkSoft = Color.parseColor("#6E6557")
        val accent = Color.parseColor("#F3C64F")

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(bgPaper)
            setPadding(72, 96, 72, 96)
        }

        val badge = TextView(this).apply {
            text = "序点强提醒"
            setTextColor(ink)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            typeface = Typeface.DEFAULT_BOLD
            setPadding(36, 14, 36, 14)
            background = GradientDrawable().apply {
                setColor(accent)
                cornerRadius = 48f
            }
        }
        root.addView(badge)

        val titleView = TextView(this).apply {
            text = alarmTitle
            setTextColor(ink)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 28f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding(0, 64, 0, 24)
        }
        root.addView(titleView)

        val hint = TextView(this).apply {
            text = "请确认处理或延后 10 分钟"
            setTextColor(inkSoft)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, 96)
        }
        root.addView(hint)

        fun addActionButton(label: String, bgColor: Int, fgColor: Int, onClick: () -> Unit) {
            val btn = Button(this).apply {
                text = label
                setTextColor(fgColor)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                isAllCaps = false
                background = GradientDrawable().apply {
                    setColor(bgColor)
                    cornerRadius = 28f
                }
                setOnClickListener { onClick() }
            }
            val params = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 28
            }
            root.addView(btn, params)
        }

        addActionButton("我已处理", ink, bgPaper) {
            stopAlert()
            cancelNotification()
            val launch = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(MainActivity.EXTRA_HANDLED_ITEM_ID, itemId)
            }
            startActivity(launch)
            finish()
        }

        addActionButton("10 分钟后再响", accent, ink) {
            stopAlert()
            cancelNotification()
            val snoozeAt = System.currentTimeMillis() + 10 * 60 * 1000L
            // 使用独立 snooze ID，避免覆盖同一事项后续的正式阶段强闹钟。
            val baseKey = if (itemId.isNotEmpty()) itemId.hashCode() else alarmId
            val snoozeId = 0x40000000 or (baseKey and 0x3FFFFFFF)
            AlarmScheduler.schedule(this, snoozeId, itemId, alarmTitle, snoozeAt)
            finish()
        }

        addActionButton("关闭闹钟", Color.parseColor("#ECE6D8"), ink) {
            stopAlert()
            cancelNotification()
            finish()
        }

        return root
    }

    private fun cancelNotification() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val id = if (itemId.isNotEmpty()) itemId.hashCode() and 0x7FFFFFFF else alarmId
        if (id != 0) manager.cancel(id)
        val receiverId = if (alarmId != 0) alarmId else 991002
        if (receiverId != id) manager.cancel(receiverId)
    }

    private fun startAlert() {
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val rt = RingtoneManager.getRingtone(this, uri)
            if (rt != null) {
                rt.audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    rt.isLooping = true
                }
                rt.play()
                ringtone = rt
            }
        } catch (_: Exception) {
        }

        try {
            vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            val pattern = longArrayOf(0, 600, 400, 600, 400)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator?.vibrate(VibrationEffect.createWaveform(pattern, 0))
            } else {
                @Suppress("DEPRECATION")
                vibrator?.vibrate(pattern, 0)
            }
        } catch (_: Exception) {
        }
    }

    private fun stopAlert() {
        try {
            ringtone?.stop()
        } catch (_: Exception) {
        }
        ringtone = null
        try {
            vibrator?.cancel()
        } catch (_: Exception) {
        }
        vibrator = null
    }

    override fun onDestroy() {
        stopAlert()
        super.onDestroy()
    }
}
