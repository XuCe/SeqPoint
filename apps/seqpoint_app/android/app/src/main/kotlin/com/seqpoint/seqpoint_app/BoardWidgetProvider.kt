package com.seqpoint.seqpoint_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONObject

/**
 * Android 桌面暖纸便签墙小组件。
 *
 * 读取 `home_widget` 写入的 `board_payload` JSON，展示今日剩余/逾期数量、
 * 前几条未挂起待办与置顶便签摘要；右上角 `+ 记一笔` 通过 `seqpoint://open/capture` 直达快记页。
 */
class BoardWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = HomeWidgetPlugin.getData(context)
        val raw = prefs.getString("board_payload", null)
        val payload = try {
            if (raw.isNullOrBlank()) JSONObject() else JSONObject(raw)
        } catch (_: Exception) {
            JSONObject()
        }

        val todayRemaining = payload.optInt("todayRemaining", 0)
        val overdueCount = payload.optInt("overdueCount", 0)
        val items = payload.optJSONArray("items")
        val pinnedNotes = payload.optJSONArray("pinnedNotes")

        val itemLines = SpannableStringBuilder()
        val overdueColor = android.graphics.Color.parseColor("#B43C2F")
        if (items != null && items.length() > 0) {
            for (i in 0 until minOf(items.length(), 5)) {
                val obj = items.optJSONObject(i) ?: continue
                val title = obj.optString("title", "")
                val due = obj.optString("dueLabel", "")
                val important = obj.optBoolean("important", false)
                val overdue = obj.optBoolean("overdue", false)
                if (itemLines.isNotEmpty()) itemLines.append("\n")
                if (overdue) {
                    val start = itemLines.length
                    itemLines.append("[逾期] ")
                    itemLines.setSpan(
                        ForegroundColorSpan(overdueColor),
                        start,
                        itemLines.length,
                        Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
                    )
                }
                if (important) itemLines.append("★ ")
                itemLines.append(title)
                if (due.isNotEmpty()) itemLines.append("  ").append(due)
            }
        } else {
            itemLines.append("今日暂无待办")
        }

        val noteLine = if (pinnedNotes != null && pinnedNotes.length() > 0) {
            val first = pinnedNotes.optJSONObject(0)
            first?.optString("title")?.takeIf { it.isNotBlank() } ?: "打开查看便签墙"
        } else {
            "轻点打开序点"
        }

        val openMainIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openMainPending = PendingIntent.getActivity(
            context,
            2001,
            openMainIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val captureIntent = Intent(Intent.ACTION_VIEW, Uri.parse("seqpoint://open/capture")).apply {
            setPackage(context.packageName)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val capturePending = PendingIntent.getActivity(
            context,
            2002,
            captureIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val badgeText = if (overdueCount > 0) {
            "待办 $todayRemaining · 逾期 $overdueCount"
        } else {
            "待办 $todayRemaining"
        }

        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_board).apply {
                setTextViewText(R.id.widget_badge, badgeText)
                setTextViewText(R.id.widget_items, itemLines)
                setTextViewText(R.id.widget_note_hint, noteLine)
                setOnClickPendingIntent(R.id.widget_root, openMainPending)
                setOnClickPendingIntent(R.id.widget_btn_capture, capturePending)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
