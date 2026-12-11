package com.example.fyp

import android.content.ContentValues
import android.content.Intent
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    private val donationChannel = "bakery_donations"
    private val bakeryAlertChannel = "bakery_alerts"
    private val openAlertAction = "com.example.fyp.OPEN_NOTIFICATION"
    private val legacyDonationAction = "com.example.fyp.OPEN_DONATION_NOTIFICATION"
    private var notificationBridge: MethodChannel? = null

    private fun isAlertIntent(intent: Intent): Boolean =
        intent.action == openAlertAction || intent.action == legacyDonationAction

    private fun takeAlertIntent(): Map<String, String>? {
        val source = intent ?: return null
        if (!isAlertIntent(source)) return null
        val id = source.getStringExtra("notificationId") ?: return null
        val user = source.getStringExtra("recipientUserId") ?: return null
        source.action = null
        return mapOf("notificationId" to id, "recipientUserId" to user)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (isAlertIntent(intent)) {
            setIntent(intent)
            notificationBridge?.invokeMethod("notificationOpened", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(NotificationChannel(
                donationChannel, "Donation updates", NotificationManager.IMPORTANCE_HIGH))
            manager.createNotificationChannel(NotificationChannel(
                bakeryAlertChannel, "Bakery alerts", NotificationManager.IMPORTANCE_HIGH))
        }
        notificationBridge = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "smart_bakery/donation_notifications").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "openNotificationSettings" -> {
                        val settings = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        } else {
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName"))
                        }
                        startActivity(settings)
                        result.success(null)
                    }
                    "takeOpened" -> result.success(takeAlertIntent())
                    "show" -> {
                        val id = call.argument<String>("notificationId")
                        val user = call.argument<String>("recipientUserId")
                        if (id == null || user == null || !manager.areNotificationsEnabled()) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val channel = if (call.argument<String>("notificationType") == "DONATION_STATUS") {
                            donationChannel
                        } else {
                            bakeryAlertChannel
                        }
                        val open = Intent(this@MainActivity, MainActivity::class.java)
                            .setAction(openAlertAction)
                            .setData(Uri.parse("smart-bakery-notification://alert/$id"))
                            .putExtra("notificationId", id)
                            .putExtra("recipientUserId", user)
                            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        val tap = PendingIntent.getActivity(this@MainActivity, 0, open,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                        @Suppress("DEPRECATION")
                        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                            Notification.Builder(this@MainActivity, channel)
                        else Notification.Builder(this@MainActivity).setPriority(Notification.PRIORITY_HIGH)
                            .setDefaults(Notification.DEFAULT_SOUND)
                        manager.notify(id, 0, builder.setSmallIcon(android.R.drawable.ic_dialog_info)
                            .setContentTitle(call.argument<String>("title") ?: "Smart Bakery alert")
                            .setContentText(call.argument<String>("body") ?: "Tap to view the alert.")
                            .setVisibility(Notification.VISIBILITY_PRIVATE)
                            .setContentIntent(tap).setOnlyAlertOnce(true).setAutoCancel(true).build())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "smart_bakery/report_exports").setMethodCallHandler { call, result ->
            if (call.method != "saveToDownloads") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val filename = call.argument<String>("filename")
            val mimeType = call.argument<String>("mimeType")
            val bytes = call.argument<ByteArray>("bytes")
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
                filename == null || !filename.matches(Regex("[A-Za-z0-9_.-]{1,120}")) ||
                mimeType !in setOf("application/pdf", "text/csv") ||
                bytes == null || bytes.isEmpty()) {
                result.error("INVALID_EXPORT", "Invalid Android report export.", null)
                return@setMethodCallHandler
            }
            Thread {
                var uri: android.net.Uri? = null
                try {
                    val values = ContentValues().apply {
                        put(MediaStore.MediaColumns.DISPLAY_NAME, filename)
                        put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                        put(MediaStore.MediaColumns.RELATIVE_PATH,
                            Environment.DIRECTORY_DOWNLOADS + "/Smart Bakery")
                        put(MediaStore.MediaColumns.IS_PENDING, 1)
                    }
                    val created = contentResolver.insert(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                        ?: throw IllegalStateException("Unable to create report file.")
                    uri = created
                    contentResolver.openOutputStream(created)?.use { it.write(bytes) }
                        ?: throw IllegalStateException("Unable to write report file.")
                    contentResolver.update(created, ContentValues().apply {
                        put(MediaStore.MediaColumns.IS_PENDING, 0)
                    }, null, null)
                    runOnUiThread { result.success(filename) }
                } catch (error: Exception) {
                    uri?.let { runCatching { contentResolver.delete(it, null, null) } }
                    runOnUiThread {
                        result.error("EXPORT_FAILED", "Unable to save report to Downloads.", null)
                    }
                }
            }.start()
        }
    }
}
