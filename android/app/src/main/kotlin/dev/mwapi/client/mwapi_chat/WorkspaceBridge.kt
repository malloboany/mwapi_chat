package dev.mwapi.client.mwapi_chat

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class WorkspaceBridge(private val activity: MainActivity, messenger: BinaryMessenger) {
    private var permission: MethodChannel.Result? = null

    init {
        val backup = MethodChannel(messenger, "mwapi/backup")
        backup.setMethodCallHandler { call, result ->
            val encrypt = call.method == "encrypt"
            if (!encrypt && call.method != "decrypt") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val key = call.argument<ByteArray>("key")
            val data = call.argument<ByteArray>("data")
            val aad = call.argument<ByteArray>("aad")
            if (key?.size != 32 || data == null || data.size > 32 * 1024 * 1024 + 28 || aad?.size != 8) {
                result.error("backup", null, null)
                return@setMethodCallHandler
            }
            Thread {
                try {
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    val secret = SecretKeySpec(key, "AES")
                    val nonce = if (encrypt) ByteArray(12).also(SecureRandom()::nextBytes)
                        else data.copyOfRange(0, 12)
                    val mode = if (encrypt) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE
                    cipher.init(mode, secret, GCMParameterSpec(128, nonce))
                    cipher.updateAAD(aad)
                    val output = if (encrypt) nonce + cipher.doFinal(data)
                        else cipher.doFinal(data, 12, data.size - 12)
                    activity.runOnUiThread { result.success(output) }
                } catch (_: Exception) {
                    activity.runOnUiThread { result.error("backup", null, null) }
                }
            }.start()
        }
        MethodChannel(messenger, "mwapi/tasks").setMethodCallHandler { call, result ->
            when (call.method) {
                "permission" -> requestPermission(result)
                "schedule" -> {
                    val id = (call.argument<Number>("id"))?.toLong()
                    val times = call.argument<List<Number>>("times")
                    if (id == null || times == null || times.size > 4) {
                        result.error("tasks", null, null)
                    } else {
                        try {
                            TaskReminder.replace(activity, id, times.map(Number::toLong),
                                call.argument<String>("title") ?: "MWAPI Chat",
                                call.argument<String>("body") ?: "")
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("tasks", null, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requestPermission(result: MethodChannel.Result) {
        val manager = activity.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT < 33 ||
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            result.success(manager.areNotificationsEnabled())
        } else if (permission == null) {
            permission = result
            activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), permissionCode)
        } else {
            result.success(false)
        }
    }

    fun onPermissionResult(requestCode: Int, grants: IntArray) {
        if (requestCode != permissionCode) return
        permission?.success(grants.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        permission = null
    }

    companion object {
        private const val permissionCode = 7110
    }
}

class TaskReminder : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(channelId,
                context.getString(R.string.mwapi_scheduled_tasks_channel), NotificationManager.IMPORTANCE_DEFAULT))
        }
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channelId)
            else Notification.Builder(context)
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle(intent.getStringExtra("title") ?: context.getString(R.string.mwapi_app_name))
            .setContentText(intent.getStringExtra("body") ?: "")
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        manager.notify(intent.action, 0, notification)
    }

    companion object {
        private const val channelId = "mwapi_tasks"

        fun replace(context: Context, id: Long, times: List<Long>, title: String, body: String) {
            val alarm = context.getSystemService(AlarmManager::class.java)
            for (index in 0 until 4) {
                val intent = Intent(context, TaskReminder::class.java)
                    .setAction("dev.mwapi.client.task.$id.$index")
                    .putExtra("title", title)
                    .putExtra("body", body)
                val flags = PendingIntent.FLAG_IMMUTABLE
                val previous = PendingIntent.getBroadcast(context, 0, intent, flags or PendingIntent.FLAG_NO_CREATE)
                if (previous != null) {
                    alarm.cancel(previous)
                    previous.cancel()
                }
                val time = times.getOrNull(index) ?: continue
                if (time <= System.currentTimeMillis()) continue
                val pending = PendingIntent.getBroadcast(context, 0, intent, flags or PendingIntent.FLAG_UPDATE_CURRENT)
                alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, pending)
            }
        }
    }
}
