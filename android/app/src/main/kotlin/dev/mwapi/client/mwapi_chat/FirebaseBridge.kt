package dev.mwapi.client.mwapi_chat

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import com.google.firebase.FirebaseApp
import com.google.firebase.analytics.FirebaseAnalytics
import com.google.firebase.crashlytics.FirebaseCrashlytics
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal object MwapiNotifications {
    const val channel = "mwapi_updates"

    fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT >= 26) {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(
                    channel,
                    context.getString(R.string.mwapi_updates_channel),
                    NotificationManager.IMPORTANCE_DEFAULT,
                )
            )
        }
    }

    fun allowed(context: Context): Boolean =
        (Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
            context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    fun show(context: Context, title: String, body: String): Boolean {
        if (!allowed(context)) return false
        createChannel(context)
        val intent = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        @Suppress("DEPRECATION")
        val notification = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel) else Notification.Builder(context)
        context.getSystemService(NotificationManager::class.java).notify(
            (System.currentTimeMillis() and 0x7fffffff).toInt(),
            notification.setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(title.take(200)).setContentText(body.take(1000))
                .setStyle(Notification.BigTextStyle().bigText(body.take(1000)))
                .setContentIntent(pending).setAutoCancel(true).build()
        )
        return true
    }
}

class MwapiMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val title = message.notification?.title ?: message.data["title"] ?: "MWAPI Chat"
        val body = message.notification?.body ?: message.data["body"] ?: return
        MwapiNotifications.show(this, title, body)
    }
}

internal class FirebaseBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "mwapi/firebase")
    private val configured get() = FirebaseApp.getApps(activity).isNotEmpty()

    private var pendingPermission: MethodChannel.Result? = null

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != 7104) return
        pendingPermission?.success(MwapiNotifications.allowed(activity))
        pendingPermission = null
    }

    private fun requestPermission(initial: Boolean, result: MethodChannel.Result) {
        val prefs = activity.getSharedPreferences("mwapi_notification", Context.MODE_PRIVATE)
        val asked = prefs.getBoolean("permission_asked", false)
        if (pendingPermission != null || (initial && asked) || Build.VERSION.SDK_INT < 33 || MwapiNotifications.allowed(activity)) {
            result.success(MwapiNotifications.allowed(activity))
            return
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            (!asked || activity.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS))) {
            prefs.edit().putBoolean("permission_asked", true).apply()
            pendingPermission = result
            activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7104)
            return
        } else if (!initial && Build.VERSION.SDK_INT >= 26) {
            activity.startActivity(Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, activity.packageName))
        }
        result.success(MwapiNotifications.allowed(activity))
    }

    fun register() {
        MwapiNotifications.createChannel(activity)
        channel.setMethodCallHandler { call, result ->
            if (call.method == "status") {
                result.success(mapOf("configured" to configured, "permissionRequired" to (Build.VERSION.SDK_INT >= 33), "notifications" to MwapiNotifications.allowed(activity)))
                return@setMethodCallHandler
            }
            if (!configured) {
                result.success(null)
                return@setMethodCallHandler
            }
            try {
                when (call.method) {
                    "event" -> {
                        // Only fixed, app-owned event names; no messages or key data.
                        val name = call.arguments as? String
                        if (name in setOf("chat_sent", "chat_completed", "chat_failed", "chat_branched", "assistant_started", "mcp_tool_used", "model_fallback", "firebase_test")) {
                            FirebaseAnalytics.getInstance(activity).logEvent(name!!, Bundle())
                        }
                        result.success(null)
                    }
                    "testTelemetry" -> {
                        FirebaseAnalytics.getInstance(activity).logEvent("firebase_test", Bundle())
                        FirebaseCrashlytics.getInstance().recordException(RuntimeException("Manual Firebase verification"))
                        result.success(true)
                    }
                    "nonfatal" -> {
                        val kind = (call.argument<String>("kind") ?: "DartError").take(100).replace(Regex("[^a-zA-Z0-9_]"), "")
                        val frames = (call.argument<List<String>>("frames") ?: emptyList()).take(40)
                        val exception = RuntimeException("Flutter: $kind")
                        exception.stackTrace = frames.map { StackTraceElement("Dart", it.take(180), null, -1) }.toTypedArray()
                        FirebaseCrashlytics.getInstance().recordException(exception)
                        result.success(true)
                    }
                    "initialNotificationPermission", "notificationPermission" -> {
                        requestPermission(call.method == "initialNotificationPermission", result)
                    }
                    "token" -> FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                        if (task.isSuccessful) result.success(task.result) else result.error("fcm", "FCM token unavailable.", null)
                    }
                    "testNotification" -> result.success(MwapiNotifications.show(
                        activity,
                        activity.getString(R.string.mwapi_app_name),
                        activity.getString(R.string.mwapi_firebase_notification_test),
                    ))
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("firebase", "Firebase service unavailable.", null)
            }
        }
    }
}
