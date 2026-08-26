package com.igris.igris_mobile

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val NOTIF_CHANNEL = "igris/notifications"
        private const val SETTINGS_CHANNEL = "igris/settings"
    }

    private lateinit var notifEventChannel: EventChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        notifEventChannel = EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NOTIF_CHANNEL,
        )
        notifEventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                NotificationListenerService.setEventSink(events)
            }

            override fun onCancel(arguments: Any?) {
                NotificationListenerService.setEventSink(null)
            }
        })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SETTINGS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openNotificationAccess" -> {
                        openNotificationAccess()
                        result.success(true)
                    }
                    "hasNotificationAccess" -> {
                        result.success(notificationAccessGranted())
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun notificationAccessGranted(): Boolean {
        val flat = Settings.Secure.getString(
            contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        return flat.contains(ComponentName(this, NotificationListenerService::class.java).flattenToString())
    }

    private fun openNotificationAccess() {
        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
    }
}
