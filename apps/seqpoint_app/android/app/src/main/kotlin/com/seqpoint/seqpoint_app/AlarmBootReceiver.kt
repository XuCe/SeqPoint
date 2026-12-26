package com.seqpoint.seqpoint_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * 开机与应用覆盖升级后重新排定所有未触发的强闹钟。
 */
class AlarmBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == "android.intent.action.QUICKBOOT_POWERON"
        ) {
            AlarmScheduler.rescheduleAll(context)
        }
    }
}
