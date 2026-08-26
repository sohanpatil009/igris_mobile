package com.igris.igris_mobile

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import io.flutter.plugin.common.EventChannel

class NotificationListenerService : NotificationListenerService() {
    companion object {
        private const val TAG = "IgrisNotifListener"
        private var eventSink: EventChannel.EventSink? = null

        fun setEventSink(sink: EventChannel.EventSink?) {
            eventSink = sink
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence("android.title")?.toString() ?: ""
        val text = extras.getCharSequence("android.text")?.toString() ?: ""
        val appName = sbn.packageName ?: ""
        if (title.isEmpty() && text.isEmpty()) return

        val payload = mapOf(
            "notification_id" to sbn.key,
            "app_name" to appName,
            "title" to title,
            "body" to text,
            "timestamp" to System.currentTimeMillis(),
        )
        Log.d(TAG, "Notification posted: $appName - $title")
        eventSink?.success(payload)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        // not synced
    }
}
