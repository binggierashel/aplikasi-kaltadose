package com.kaltafarm.kalta_farm

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import kotlin.math.abs

object KaltaNotificationHelper {
    const val CHANNEL_ALERTS = "kalta_alerts"
    const val CHANNEL_MONITOR = "kalta_monitor_bg"
    const val PREFS_NAME = "kalta_monitor_prefs"
    const val KEY_FB_URL = "fb_url"
    const val KEY_FB_AUTH = "fb_auth"
    const val KEY_FB_ENABLED = "fb_enabled"
    const val KEY_INCIDENT_PREFIX = "inc_"
    const val KEY_ALERT_CD_PREFIX = "alert_cd_"
    const val KEY_PENDING_NOTIFS = "pending_bg_notifs"
    const val MONITOR_NOTIFICATION_ID = 1001
    const val ALERT_COOLDOWN_MS = 15L * 60L * 1000L
    private const val MAX_PENDING_NOTIFS = 50

    private val queueLock = Any()

    @Volatile
    var isAppInForeground: Boolean = false

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val alertChannel = NotificationChannel(
            CHANNEL_ALERTS,
            "Peringatan Sensor & Perangkat",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Notifikasi peringatan PPM, suhu, level air tandon, dan status perangkat."
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 300, 150, 300)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }

        val monitorChannel = NotificationChannel(
            CHANNEL_MONITOR,
            "Pemantauan Latar Belakang",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Menjaga pemantauan sensor greenhouse tetap aktif saat aplikasi ditutup."
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        }

        manager.createNotificationChannel(alertChannel)
        manager.createNotificationChannel(monitorChannel)
    }

    fun hasNotificationPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun showAlertNotification(
        context: Context,
        id: Int,
        title: String,
        body: String,
        isCritical: Boolean
    ) {
        if (!hasNotificationPermission(context)) return
        ensureChannels(context)

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(context, id, launchIntent, flags)

        val builder = NotificationCompat.Builder(context, CHANNEL_ALERTS)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(
                if (isCritical) NotificationCompat.PRIORITY_HIGH
                else NotificationCompat.PRIORITY_DEFAULT
            )
            .setCategory(
                if (isCritical) NotificationCompat.CATEGORY_ALARM
                else NotificationCompat.CATEGORY_STATUS
            )
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)

        if (isCritical) {
            builder.setDefaults(NotificationCompat.DEFAULT_ALL)
        } else {
            builder.setSilent(true)
        }

        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(id, builder.build())
    }

    fun stableNotifId(deviceId: String, alertKey: String): Int {
        return 10000 + (("$deviceId:$alertKey").hashCode() and 0x3FFF)
    }

    fun canNotifyAndRecord(
        context: Context,
        deviceId: String,
        alertKey: String,
        cooldownMs: Long = ALERT_COOLDOWN_MS
    ): Boolean {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val prefKey = "${KEY_ALERT_CD_PREFIX}${deviceId}_$alertKey"
        val nowMs = System.currentTimeMillis()
        val lastMs = prefs.getLong(prefKey, 0L)
        if (lastMs > 0L && (nowMs - lastMs) < cooldownMs) {
            return false
        }
        prefs.edit().putLong(prefKey, nowMs).apply()
        return true
    }

    fun saveIncidentCode(context: Context, deviceId: String, incidentCode: String) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY_INCIDENT_PREFIX + deviceId, incidentCode).apply()
    }

    fun getIncidentCode(context: Context, deviceId: String): String {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString(KEY_INCIDENT_PREFIX + deviceId, "") ?: ""
    }

    fun enqueueBackgroundNotification(
        context: Context,
        deviceId: String,
        title: String,
        body: String,
        type: String,
        severity: String,
        timeMs: Long = System.currentTimeMillis()
    ) {
        synchronized(queueLock) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_PENDING_NOTIFS, "[]") ?: "[]"
            val arr = try {
                JSONArray(raw)
            } catch (_: Exception) {
                JSONArray()
            }

            val obj = JSONObject().apply {
                put("deviceId", deviceId)
                put("title", title)
                put("text", body)
                put("type", type)
                put("severity", severity)
                put("timeMs", timeMs)
            }
            arr.put(obj)

            // Batasi maksimal 50 antrean terbaru
            val trimmed = if (arr.length() > MAX_PENDING_NOTIFS) {
                val next = JSONArray()
                for (i in (arr.length() - MAX_PENDING_NOTIFS) until arr.length()) {
                    next.put(arr.get(i))
                }
                next
            } else {
                arr
            }

            prefs.edit().putString(KEY_PENDING_NOTIFS, trimmed.toString()).apply()
        }
    }

    fun drainBackgroundNotifications(context: Context): List<Map<String, Any>> {
        synchronized(queueLock) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_PENDING_NOTIFS, "") ?: ""
            if (raw.isBlank() || raw == "[]") return emptyList()

            prefs.edit().remove(KEY_PENDING_NOTIFS).apply()

            val result = mutableListOf<Map<String, Any>>()
            try {
                val arr = JSONArray(raw)
                for (i in 0 until arr.length()) {
                    val item = arr.optJSONObject(i) ?: continue
                    result.add(
                        mapOf(
                            "deviceId" to item.optString("deviceId", ""),
                            "title" to item.optString("title", ""),
                            "text" to item.optString("text", ""),
                            "type" to item.optString("type", "sensor"),
                            "severity" to item.optString("severity", "warning"),
                            "timeMs" to item.optLong("timeMs", System.currentTimeMillis())
                        )
                    )
                }
            } catch (_: Exception) {}
            return result
        }
    }
}

class KaltaBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_LOCKED_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            try {
                val prefs = context.getSharedPreferences(
                    KaltaNotificationHelper.PREFS_NAME,
                    Context.MODE_PRIVATE
                )
                val enabled = prefs.getBoolean(KaltaNotificationHelper.KEY_FB_ENABLED, false)
                val fbUrl = prefs.getString(KaltaNotificationHelper.KEY_FB_URL, "") ?: ""
                val fbAuth = prefs.getString(KaltaNotificationHelper.KEY_FB_AUTH, "") ?: ""
                if (enabled && fbUrl.isNotBlank()) {
                    KaltaMonitorService.start(context, fbUrl, fbAuth)
                }
            } catch (_: Exception) {
                // Abaikan jika device masih dalam mode direct-boot / storage terkunci
            }
        }
    }
}

class KaltaMonitorService : Service() {
    companion object {
        private const val POLL_INTERVAL_SEC = 30L
        private const val DUMMY_DEVICE_ID = "ESP32S3-DUMMY"
        private const val OFFLINE_TIMEOUT_MS = 60_000L

        fun start(context: Context, firebaseUrl: String, firebaseAuth: String) {
            val prefs = context.getSharedPreferences(
                KaltaNotificationHelper.PREFS_NAME,
                Context.MODE_PRIVATE
            )
            prefs.edit()
                .putString(KaltaNotificationHelper.KEY_FB_URL, firebaseUrl.trimEnd('/'))
                .putString(KaltaNotificationHelper.KEY_FB_AUTH, firebaseAuth.trim())
                .putBoolean(KaltaNotificationHelper.KEY_FB_ENABLED, true)
                .apply()

            val intent = Intent(context, KaltaMonitorService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
                // Abaikan jika OEM membatasi startForegroundService dari background
            }
        }

        fun stop(context: Context) {
            val prefs = context.getSharedPreferences(
                KaltaNotificationHelper.PREFS_NAME,
                Context.MODE_PRIVATE
            )
            prefs.edit().putBoolean(KaltaNotificationHelper.KEY_FB_ENABLED, false).apply()
            try {
                context.stopService(Intent(context, KaltaMonitorService::class.java))
            } catch (_: Exception) {}
        }
    }

    private var scheduler: ScheduledExecutorService? = null
    private val lastSeenTeleMs = mutableMapOf<String, Long>()
    private val lastSeenLocalMs = mutableMapOf<String, Long>()
    private val lastSeenPpm = mutableMapOf<String, Int>()
    private val lastSpikeAlertMs = mutableMapOf<String, Long>()

    override fun onCreate() {
        super.onCreate()
        KaltaNotificationHelper.ensureChannels(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val prefs = getSharedPreferences(KaltaNotificationHelper.PREFS_NAME, Context.MODE_PRIVATE)
        val enabled = prefs.getBoolean(KaltaNotificationHelper.KEY_FB_ENABLED, false)
        val fbUrl = prefs.getString(KaltaNotificationHelper.KEY_FB_URL, "") ?: ""

        if (!enabled || fbUrl.isBlank()) {
            stopSelf()
            return START_NOT_STICKY
        }

        val ongoing = buildOngoingNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    KaltaNotificationHelper.MONITOR_NOTIFICATION_ID,
                    ongoing,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                startForeground(KaltaNotificationHelper.MONITOR_NOTIFICATION_ID, ongoing)
            }
        } catch (_: Exception) {
            stopSelf()
            return START_NOT_STICKY
        }

        startPolling()
        return START_STICKY
    }

    private fun buildOngoingNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pi = PendingIntent.getActivity(this, 0, launchIntent, piFlags)

        return NotificationCompat.Builder(this, KaltaNotificationHelper.CHANNEL_MONITOR)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Kalta Dose Monitoring Aktif")
            .setContentText("Memantau PPM, suhu, dan tandon greenhouse di latar belakang")
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .build()
    }

    private fun startPolling() {
        if (scheduler != null && !scheduler!!.isShutdown) return
        scheduler = Executors.newSingleThreadScheduledExecutor()
        scheduler?.scheduleWithFixedDelay(
            { pollFirebaseOnce() },
            3L,
            POLL_INTERVAL_SEC,
            TimeUnit.SECONDS
        )
    }

    private fun pollFirebaseOnce() {
        // Saat aplikasi sedang terbuka di layar, biarkan Flutter AppState yang menangani alert
        if (KaltaNotificationHelper.isAppInForeground) return

        val prefs = getSharedPreferences(KaltaNotificationHelper.PREFS_NAME, Context.MODE_PRIVATE)
        val fbUrl = prefs.getString(KaltaNotificationHelper.KEY_FB_URL, "") ?: ""
        val fbAuth = prefs.getString(KaltaNotificationHelper.KEY_FB_AUTH, "") ?: ""
        if (fbUrl.isBlank()) return

        try {
            val shallowRaw = httpGet(buildUrl(fbUrl, "/devices", fbAuth, shallow = true)) ?: return
            if (shallowRaw == "null" || !shallowRaw.startsWith("{")) return
            val shallowObj = JSONObject(shallowRaw)
            val keys = shallowObj.keys()
            val nowMs = System.currentTimeMillis()

            while (keys.hasNext()) {
                val devId = keys.next()
                if (devId == DUMMY_DEVICE_ID) continue

                val infoRaw = httpGet(buildUrl(fbUrl, "/devices/$devId/info", fbAuth))
                val teleRaw = httpGet(buildUrl(fbUrl, "/devices/$devId/telemetry", fbAuth))
                val cfgRaw = httpGet(buildUrl(fbUrl, "/devices/$devId/config", fbAuth))

                val info = parseJsonObject(infoRaw)
                val tele = parseJsonObject(teleRaw) ?: continue
                val cfg = parseJsonObject(cfgRaw)
                val limits = cfg?.optJSONObject("limits")

                val devName = info?.optString("name", devId)?.takeIf { it.isNotBlank() } ?: devId
                val ppm = tele.optInt("ppm", 0)
                val temp = tele.optDouble("temp", 0.0)
                val water = tele.optInt("water", 100)
                val teleOnline = tele.optBoolean("online", false)
                val dryProbe = tele.optBoolean("dryProbe", false)
                val dosingSafetyLocked = tele.optBoolean("dosingSafetyLocked", false)
                val ppmSpike = tele.optBoolean("ppmSpike", false)
                val ppmSpikeFrom = tele.optInt("ppmSpikeFrom", 0)
                val ppmSpikeTo = tele.optInt("ppmSpikeTo", 0)
                val lastUpdateMs = tele.optLong("lastUpdateMs", 0L)

                val minPpm = limits?.optInt("minPpm", 1800) ?: 1800
                val maxPpm = limits?.optInt("maxPpm", 2200) ?: 2200
                val tempMin = limits?.optDouble("tempMin", 20.0) ?: 20.0
                val tempMax = limits?.optDouble("tempMax", 32.0) ?: 32.0

                val prevSeenMs = lastSeenTeleMs[devId]
                val isOnline: Boolean = if (!teleOnline) {
                    false
                } else if (lastUpdateMs > 0L) {
                    if (prevSeenMs == null || prevSeenMs != lastUpdateMs) {
                        lastSeenTeleMs[devId] = lastUpdateMs
                        lastSeenLocalMs[devId] = nowMs
                        if (lastUpdateMs > 1_700_000_000_000L) {
                            abs(nowMs - lastUpdateMs) <= OFFLINE_TIMEOUT_MS
                        } else {
                            true
                        }
                    } else {
                        val lastLocal = lastSeenLocalMs[devId] ?: nowMs
                        (nowMs - lastLocal) <= OFFLINE_TIMEOUT_MS
                    }
                } else {
                    true
                }

                if (isOnline) {
                    val prevPpm = lastSeenPpm[devId]
                    val suddenJump = prevPpm != null && prevPpm > 0 && ppm > 0 && abs(ppm - prevPpm) >= 300
                    val lastSpikeAt = lastSpikeAlertMs[devId] ?: 0L
                    if ((ppmSpike || suddenJump) && (nowMs - lastSpikeAt) >= KaltaNotificationHelper.ALERT_COOLDOWN_MS) {
                        val fromVal = if (ppmSpike && ppmSpikeFrom > 0) ppmSpikeFrom else (prevPpm ?: ppm)
                        val toVal = if (ppmSpike && (ppmSpikeTo > 0 || ppmSpikeFrom > 0)) ppmSpikeTo else ppm
                        val diffVal = abs(toVal - fromVal)
                        lastSpikeAlertMs[devId] = nowMs
                        notifyAlert(
                            devId = devId,
                            alertKey = "ppm_spike",
                            title = "Lonjakan TDS tidak normal",
                            body = "$devName: Perubahan mendadak dari $fromVal ppm ke $toVal ppm (selisih $diffVal ppm). Periksa sensor TDS atau kondisi larutan.",
                            type = "sensor",
                            severity = "critical"
                        )
                    }
                    if (ppm > 0) {
                        lastSeenPpm[devId] = ppm
                    }
                }

                val prevIncident = KaltaNotificationHelper.getIncidentCode(this, devId)
                var incidentCode = ""

                if (!isOnline) {
                    incidentCode = "offline"
                    if (prevIncident != incidentCode) {
                        notifyAlert(
                            devId = devId,
                            alertKey = "offline",
                            title = "Perangkat tidak terhubung",
                            body = "$devName tidak mengirim data. Periksa daya dan koneksi WiFi ESP32-S3.",
                            type = "offline",
                            severity = "critical"
                        )
                    }
                } else {
                    if (prevIncident == "offline") {
                        // Catat ke riwayat aplikasi tanpa membunyikan spam notifikasi sistem
                        KaltaNotificationHelper.enqueueBackgroundNotification(
                            context = this,
                            deviceId = devId,
                            title = "Perangkat kembali terhubung",
                            body = "$devName kembali online dan mengirim telemetri.",
                            type = "offline",
                            severity = "info"
                        )
                    }

                    if (water < 50) {
                        incidentCode = "water_low"
                        if (prevIncident != incidentCode) {
                            notifyAlert(
                                devId = devId,
                                alertKey = "water_low",
                                title = "Level air tandon RENDAH",
                                body = "$devName: Sensor pelampung mendeteksi Air Habis. Pompa autodosing dikunci.",
                                type = "sensor",
                                severity = "critical"
                            )
                        }
                    } else if (dryProbe) {
                        incidentCode = "dry_probe"
                        if (prevIncident != incidentCode) {
                            notifyAlert(
                                devId = devId,
                                alertKey = "dry_probe",
                                title = "Probe TDS terangkat / kering",
                                body = "$devName: Pembacaan TDS di bawah 20 ppm. Periksa apakah probe terendam di larutan; dosing dijeda.",
                                type = "sensor",
                                severity = "critical"
                            )
                        }
                    } else if (dosingSafetyLocked) {
                        incidentCode = "dosing_locked"
                        if (prevIncident != incidentCode) {
                            notifyAlert(
                                devId = devId,
                                alertKey = "dosing_locked",
                                title = "Dosing dikunci — cek jerigen A/B",
                                body = "$devName: PPM tidak kunjung naik setelah 10 siklus dosing. Periksa stok nutrisi A/B atau selang pompa.",
                                type = "sensor",
                                severity = "critical"
                            )
                        }
                    } else if (ppm > maxPpm) {
                        incidentCode = "ppm_high"
                        if (prevIncident != incidentCode) {
                            notifyAlert(
                                devId = devId,
                                alertKey = "ppm_high",
                                title = "Nutrisi melebihi batas atas",
                                body = "$devName: Pembacaan $ppm ppm melampaui batas $maxPpm ppm.",
                                type = "sensor",
                                severity = "critical"
                            )
                        }
                    } else if (ppm > 0 && ppm < minPpm) {
                        incidentCode = "ppm_low"
                        if (prevIncident != incidentCode) {
                            notifyAlert(
                                devId = devId,
                                alertKey = "ppm_low",
                                title = "Nutrisi di bawah batas bawah",
                                body = "$devName: Pembacaan $ppm ppm di bawah batas $minPpm ppm.",
                                type = "sensor",
                                severity = "warning"
                            )
                        }
                    } else if (temp > 0.0 && (temp < tempMin || temp > tempMax)) {
                        incidentCode = "temp_out"
                        if (prevIncident != incidentCode) {
                            notifyAlert(
                                devId = devId,
                                alertKey = "temp_out",
                                title = "Suhu larutan di luar ambang batas",
                                body = String.format(
                                    "%s: Suhu %.1f °C di luar rentang %.1f–%.1f °C.",
                                    devName, temp, tempMin, tempMax
                                ),
                                type = "sensor",
                                severity = "warning"
                            )
                        }
                    }
                }

                KaltaNotificationHelper.saveIncidentCode(this, devId, incidentCode)
            }
        } catch (_: Exception) {
            // Abaikan error jaringan sementara; akan dicoba lagi pada siklus polling berikutnya
        }
    }

    private fun notifyAlert(
        devId: String,
        alertKey: String,
        title: String,
        body: String,
        type: String,
        severity: String
    ) {
        if (!KaltaNotificationHelper.canNotifyAndRecord(this, devId, alertKey)) {
            return
        }
        val isCritical = severity == "critical"
        val notifId = KaltaNotificationHelper.stableNotifId(devId, alertKey)
        KaltaNotificationHelper.showAlertNotification(
            context = this,
            id = notifId,
            title = title,
            body = body,
            isCritical = isCritical
        )
        // Simpan ke antrean agar otomatis masuk ke daftar Notifikasi saat aplikasi dibuka
        KaltaNotificationHelper.enqueueBackgroundNotification(
            context = this,
            deviceId = devId,
            title = title,
            body = body,
            type = type,
            severity = severity
        )
    }

    private fun buildUrl(
        baseUrl: String,
        path: String,
        auth: String,
        shallow: Boolean = false
    ): String {
        val sb = StringBuilder(baseUrl).append(path).append(".json")
        val params = mutableListOf<String>()
        if (auth.isNotEmpty()) {
            params.add("auth=${URLEncoder.encode(auth, "UTF-8")}")
        }
        if (shallow) {
            params.add("shallow=true")
        }
        if (params.isNotEmpty()) {
            sb.append("?").append(params.joinToString("&"))
        }
        return sb.toString()
    }

    private fun httpGet(urlStr: String): String? {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 6000
                readTimeout = 6000
                setRequestProperty("Accept", "application/json")
            }
            if (conn.responseCode in 200..299) {
                conn.inputStream.bufferedReader().use { it.readText().trim() }
            } else {
                null
            }
        } catch (_: Exception) {
            null
        } finally {
            conn?.disconnect()
        }
    }

    private fun parseJsonObject(raw: String?): JSONObject? {
        if (raw.isNullOrBlank() || raw == "null" || !raw.startsWith("{")) return null
        return try {
            JSONObject(raw)
        } catch (_: Exception) {
            null
        }
    }

    override fun onDestroy() {
        scheduler?.shutdownNow()
        scheduler = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
