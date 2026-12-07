package com.kaltafarm.kalta_farm

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.kaltafarm.kalta_farm/native"
        private const val REQ_PICK_BIN = 9102
        private const val REQ_PICK_IMAGES = 9103
        private const val REQ_CAPTURE_PHOTO = 9104
        private const val REQ_POST_NOTIFICATIONS = 9105
    }

    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingCameraFile: File? = null

    override fun onResume() {
        super.onResume()
        KaltaNotificationHelper.isAppInForeground = true
    }

    override fun onPause() {
        KaltaNotificationHelper.isAppInForeground = false
        super.onPause()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_POST_NOTIFICATIONS &&
            grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        ) {
            KaltaNotificationHelper.ensureChannels(this)
            val prefs = getSharedPreferences(
                KaltaNotificationHelper.PREFS_NAME,
                MODE_PRIVATE
            )
            val enabled = prefs.getBoolean(KaltaNotificationHelper.KEY_FB_ENABLED, false)
            val fbUrl = prefs.getString(KaltaNotificationHelper.KEY_FB_URL, "") ?: ""
            val fbAuth = prefs.getString(KaltaNotificationHelper.KEY_FB_AUTH, "") ?: ""
            if (enabled && fbUrl.isNotBlank()) {
                KaltaMonitorService.start(this, fbUrl, fbAuth)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) {
                            result.error("INVALID_URL", "URL kosong", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_FAILED", e.message, null)
                        }
                    }

                    "pickBinFile" -> {
                        if (pendingPickResult != null) {
                            result.error("BUSY", "Pemilih file sedang terbuka", null)
                            return@setMethodCallHandler
                        }
                        pendingPickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        startActivityForResult(intent, REQ_PICK_BIN)
                    }

                    "pickImages" -> {
                        if (pendingPickResult != null) {
                            result.error("BUSY", "Pemilih gambar sedang terbuka", null)
                            return@setMethodCallHandler
                        }
                        val allowMultiple = call.argument<Boolean>("allowMultiple") ?: false
                        pendingPickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, allowMultiple)
                        }
                        startActivityForResult(intent, REQ_PICK_IMAGES)
                    }

                    "capturePhoto" -> {
                        if (pendingPickResult != null) {
                            result.error("BUSY", "Kamera sedang terbuka", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val photoFile = File(
                                cacheDir,
                                "ml_cam_${System.currentTimeMillis()}.jpg"
                            )
                            val photoUri = FileProvider.getUriForFile(
                                this,
                                "${applicationContext.packageName}.fileprovider",
                                photoFile
                            )
                            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                                putExtra(MediaStore.EXTRA_OUTPUT, photoUri)
                                addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            pendingCameraFile = photoFile
                            pendingPickResult = result
                            startActivityForResult(intent, REQ_CAPTURE_PHOTO)
                        } catch (e: Exception) {
                            pendingCameraFile = null
                            pendingPickResult = null
                            result.error("CAMERA_ERROR", e.message, null)
                        }
                    }

                    "requestNotificationPermission" -> {
                        KaltaNotificationHelper.ensureChannels(this)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            val granted = ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.POST_NOTIFICATIONS
                            ) == PackageManager.PERMISSION_GRANTED
                            if (!granted) {
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    REQ_POST_NOTIFICATIONS
                                )
                            }
                            result.success(granted)
                        } else {
                            result.success(true)
                        }
                    }

                    "showNotification" -> {
                        val id = call.argument<Int>("id") ?: (System.currentTimeMillis() % 100000).toInt()
                        val title = call.argument<String>("title") ?: "Kalta Dose"
                        val body = call.argument<String>("body") ?: ""
                        val isCritical = call.argument<Boolean>("isCritical") ?: false
                        KaltaNotificationHelper.showAlertNotification(
                            context = this,
                            id = id,
                            title = title,
                            body = body,
                            isCritical = isCritical
                        )
                        result.success(true)
                    }

                    "startBackgroundMonitor" -> {
                        val fbUrl = call.argument<String>("firebaseUrl") ?: ""
                        val fbAuth = call.argument<String>("firebaseAuth") ?: ""
                        if (fbUrl.isNotBlank()) {
                            KaltaMonitorService.start(this, fbUrl, fbAuth)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }

                    "stopBackgroundMonitor" -> {
                        KaltaMonitorService.stop(this)
                        result.success(true)
                    }

                    "syncIncidentState" -> {
                        val deviceId = call.argument<String>("deviceId") ?: ""
                        val incidentCode = call.argument<String>("incidentCode") ?: ""
                        if (deviceId.isNotBlank()) {
                            KaltaNotificationHelper.saveIncidentCode(this, deviceId, incidentCode)
                        }
                        result.success(true)
                    }

                    "drainBackgroundNotifications" -> {
                        val items = KaltaNotificationHelper.drainBackgroundNotifications(this)
                        result.success(items)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun copyUriToCache(uri: Uri, prefix: String, fallbackName: String): Map<String, Any> {
        var displayName = fallbackName
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (cursor.moveToFirst() && nameIdx >= 0) {
                displayName = cursor.getString(nameIdx) ?: displayName
            }
        }
        val safeName = displayName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        val outFile = File(cacheDir, "${prefix}_${System.currentTimeMillis()}_$safeName")
        contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(outFile).use { output ->
                input.copyTo(output)
            }
        }
        return mapOf(
            "path" to outFile.absolutePath,
            "name" to displayName,
            "size" to outFile.length(),
        )
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_BIN) {
            val callback = pendingPickResult
            pendingPickResult = null
            if (callback == null) return

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                callback.success(null)
                return
            }

            try {
                val uri = data.data!!
                callback.success(copyUriToCache(uri, "ota", "firmware.bin"))
            } catch (e: Exception) {
                callback.error("PICK_ERROR", e.message, null)
            }
        } else if (requestCode == REQ_PICK_IMAGES) {
            val callback = pendingPickResult
            pendingPickResult = null
            if (callback == null) return

            if (resultCode != Activity.RESULT_OK || data == null) {
                callback.success(emptyList<Map<String, Any>>())
                return
            }

            try {
                val items = mutableListOf<Map<String, Any>>()
                val clip = data.clipData
                if (clip != null && clip.itemCount > 0) {
                    for (i in 0 until clip.itemCount) {
                        val uri = clip.getItemAt(i).uri
                        items.add(copyUriToCache(uri, "ml_img_$i", "melon_$i.jpg"))
                    }
                } else if (data.data != null) {
                    items.add(copyUriToCache(data.data!!, "ml_img", "melon.jpg"))
                }
                callback.success(items)
            } catch (e: Exception) {
                callback.error("PICK_IMAGE_ERROR", e.message, null)
            }
        } else if (requestCode == REQ_CAPTURE_PHOTO) {
            val callback = pendingPickResult
            val file = pendingCameraFile
            pendingPickResult = null
            pendingCameraFile = null
            if (callback == null) return

            if (resultCode != Activity.RESULT_OK || file == null || !file.exists() || file.length() == 0L) {
                file?.delete()
                callback.success(null)
                return
            }

            callback.success(
                mapOf(
                    "path" to file.absolutePath,
                    "name" to file.name,
                    "size" to file.length(),
                )
            )
        }
    }
}
