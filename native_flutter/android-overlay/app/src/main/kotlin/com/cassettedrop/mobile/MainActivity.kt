package com.cassettedrop.mobile

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/** Native Android storage bridge for verified Flutter receive files. No WebView or JS bridge. */
class MainActivity : FlutterActivity() {
    private val executor = Executors.newSingleThreadExecutor()
    private val safFolder by lazy { SafFolderBridge(this) }
    private var notificationPermissionResult: MethodChannel.Result? = null
    private val channelName = "in.cassettedrop/native_files"
    private val notificationChannel = "cassettedrop_transfers"
    private val requestNotifications = 6103

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveVerifiedDownload" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    if (path == null || name == null) {
                        result.error("INVALID_ARGUMENT", "Expected verified file path and name.", null)
                    } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                        result.error("UNSUPPORTED", "Android 8–9: file kept in app storage. Export manually.", null)
                    } else {
                        executor.execute {
                            try {
                                val saved = saveVerifiedDownload(path, name)
                                runOnUiThread { result.success(saved) }
                            } catch (error: Exception) {
                                // Do not expose sensitive local paths through exception strings.
                                runOnUiThread { result.error("SAVE_FAILED", "Could not save to Downloads. The verified app-local file is retained.", null) }
                            }
                        }
                    }
                }
                "requestNotifications" -> requestNotificationPermission(result)
                "showTransferNotification" -> {
                    val event = call.argument<String>("event") ?: ""
                    result.success(showTransferNotification(event))
                }
                else -> if (!safFolder.handle(call, result)) result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        safFolder.onPickerResult(requestCode, resultCode, data)
    }

    private fun safeName(value: String): String {
        val cleaned = value.replace(Regex("[\\\\/<>:\"|?*\\x00-\\x1f\\x7f]"), "_")
            .trim().trimStart('.').trimEnd('.', ' ').take(150)
        return cleaned.ifBlank { "received-file" }
    }

    private fun uniqueName(name: String): String {
        val original = safeName(name)
        val dot = original.lastIndexOf('.')
        val extension = if (dot > 0 && original.length - dot <= 13) original.substring(dot) else ""
        val stem = if (extension.isNotEmpty()) original.substring(0, original.length - extension.length) else original
        // New MediaStore insert never opens an existing URI; suffix also avoids ordinary filename collisions.
        return stem.take(128) + "-" + UUID.randomUUID().toString().replace("-", "").take(12) + extension
    }

    private fun saveVerifiedDownload(path: String, requestedName: String): Map<String, String> {
        val cache = cacheDir.canonicalFile
        val source = File(path).canonicalFile
        val prefix = cache.path + File.separator
        if (!source.path.startsWith(prefix) || !source.isFile) throw SecurityException("Invalid receive path.")
        val relative = source.path.removePrefix(prefix)
        if (!relative.substringBefore(File.separator).startsWith("cassettedrop")) throw SecurityException("Not a CassetteDrop receive file.")
        // The Dart transfer protocol validates content before invoking this method.
        val expectedSize = source.length()
        if (expectedSize < 0 || expectedSize > 4L * 1024L * 1024L * 1024L) throw IOException("File too large for this client.")
        val name = uniqueName(requestedName)
        val extension = name.substringAfterLast('.', "").lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: "application/octet-stream"
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/CassetteDrop")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IOException("Could not create download.")
        try {
            val count = resolver.openOutputStream(uri, "w")?.use { output ->
                source.inputStream().use { input -> input.copyTo(output, 128 * 1024) }
            } ?: throw IOException("Could not open download.")
            if (count != expectedSize) throw IOException("Incomplete download.")
            val ready = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            if (resolver.update(uri, ready, null, null) != 1) throw IOException("Could not finalize download.")
            val actualName = resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null } ?: name
            return mapOf("uri" to uri.toString(), "name" to actualName, "location" to "Downloads/CassetteDrop")
        } catch (error: Exception) {
            try { resolver.delete(uri, null, null) } catch (_: Exception) { }
            throw error
        }
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        if (notificationPermissionResult != null) { result.success(false); return }
        notificationPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), requestNotifications)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == requestNotifications) {
            notificationPermissionResult?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            notificationPermissionResult = null
        }
    }

    private fun showTransferNotification(event: String): Boolean {
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return false
        val body = when (event) {
            "incoming" -> "A paired device wants to send a file."
            "complete" -> "A file transfer completed."
            else -> return false
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!manager.areNotificationsEnabled()) return false
        val channel = NotificationChannel(notificationChannel, "CassetteDrop transfers", NotificationManager.IMPORTANCE_DEFAULT)
        manager.createNotificationChannel(channel)
        val notification = Notification.Builder(this, notificationChannel)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("CassetteDrop")
            .setContentText(body)
            .setAutoCancel(true)
            .build()
        manager.notify((System.currentTimeMillis() and 0x7fffffff).toInt(), notification)
        return true
    }

    override fun onDestroy() {
        notificationPermissionResult?.success(false)
        notificationPermissionResult = null
        safFolder.close()
        executor.shutdown()
        super.onDestroy()
    }
}
