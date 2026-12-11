package top.vaaandark.det

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaRecorder
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.ext.SdkExtensions
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.app.Person
import androidx.core.content.FileProvider
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    companion object {
        private const val MEDIA_CHANNEL = "top.vaaandark.det/media_picker"
        private const val VOICE_CHANNEL = "top.vaaandark.det/voice_recorder"
        private const val CALL_CHANNEL = "top.vaaandark.det/call_permissions"
        private const val UPDATER_CHANNEL = "top.vaaandark.det/app_updater"
        private const val APP_LOCK_CHANNEL = "top.vaaandark.det/app_lock"
        private const val SHARE_CHANNEL = "top.vaaandark.det/share_receiver"
        private const val NETWORK_CHANNEL = "top.vaaandark.det/network"
        private const val SHORTCUTS_CHANNEL = "top.vaaandark.det/shortcuts"
        private const val ACTION_OPEN_ROOM = "top.vaaandark.det.ACTION_OPEN_ROOM"
        private const val EXTRA_ROOM_ID = "room_id"
        private const val SHARE_TARGET_CATEGORY = "top.vaaandark.det.category.SHARE_TARGET"
        private const val QR_CHANNEL = "top.vaaandark.det/qr_scanner"
        private const val NOTIFICATIONS_CHANNEL = "top.vaaandark.det/notifications"
        private const val REQUEST_PICK_IMAGES = 0x4445
        private const val REQUEST_RECORD_AUDIO = 0x4446
        private const val REQUEST_CALL_PERMISSIONS = 0x4447
        private const val REQUEST_QR_CAMERA = 0x4448
        private const val REQUEST_SCAN_QR = 0x4449
        private const val MAX_PICK_IMAGES = 20
        private const val MAX_WAVEFORM_SAMPLES = 64
    }

    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingVoiceStartResult: MethodChannel.Result? = null
    private var pendingCallPermResult: MethodChannel.Result? = null
    private var pendingQrResult: MethodChannel.Result? = null
    private var shareChannel: MethodChannel? = null
    private var pendingSharePayload: Map<String, Any?>? = null
    private var shortcutsChannel: MethodChannel? = null
    private var pendingShortcutRoomId: String? = null
    private var networkChannel: MethodChannel? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var lastNetworkKey: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleShortcutIntent(intent)
        handleShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShortcutIntent(intent)
        handleShareIntent(intent)
    }

    private var mediaRecorder: MediaRecorder? = null
    private var activeRingtone: Ringtone? = null
    private var voiceFile: File? = null
    private var voiceStartElapsedMs: Long = 0L
    private val waveformSamples = mutableListOf<Int>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val amplitudePoller = object : Runnable {
        override fun run() {
            val recorder = mediaRecorder ?: return
            try {
                val amp = recorder.maxAmplitude.coerceIn(0, 32767)
                val scaled = ((amp.toDouble() / 32767.0) * 1024.0).toInt().coerceIn(0, 1024)
                waveformSamples.add(scaled)
            } catch (_: Throwable) {
                // Ignore transient amplitude read failures while stopping.
            }
            mainHandler.postDelayed(this, 120L)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickImages" -> {
                        if (pendingPickResult != null) {
                            result.error("BUSY", "Image picker already active", null)
                            return@setMethodCallHandler
                        }
                        val allowMultiple = call.argument<Boolean>("allowMultiple") ?: true
                        pendingPickResult = result
                        launchPhotoPicker(allowMultiple)
                    }
                    "saveToPublicStorage" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val name = call.argument<String>("name")
                        val mimeType = call.argument<String>("mimeType")
                        if (sourcePath.isNullOrBlank() || name.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "sourcePath and name are required", null)
                            return@setMethodCallHandler
                        }
                        saveToPublicStorage(sourcePath, name, mimeType, result)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOICE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> handleVoiceStart(result)
                    "stop" -> handleVoiceStop(result)
                    "cancel" -> {
                        stopVoiceInternal(deleteFile = true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALL_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "request" -> {
                        val video = call.argument<Boolean>("video") ?: false
                        handleCallPermissionsRequest(video, result)
                    }
                    "startRingtone" -> {
                        startIncomingRingtone()
                        result.success(true)
                    }
                    "stopRingtone" -> {
                        stopIncomingRingtone()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATIONS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openNotificationSettings" -> {
                        val opened = try {
                            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                }
                            } else {
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:$packageName"),
                                )
                            }
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            true
                        } catch (_: Throwable) {
                            try {
                                val fallback = Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:$packageName"),
                                ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                                startActivity(fallback)
                                true
                            } catch (_: Throwable) {
                                false
                            }
                        }
                        result.success(opened)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "supportedAbis" -> {
                        result.success(Build.SUPPORTED_ABIS.toList())
                    }
                    "canRequestPackageInstalls" -> {
                        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(allowed)
                    }
                    "openInstallUnknownAppsSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            try {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName"),
                                ).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(intent)
                                result.success(true)
                            } catch (error: Throwable) {
                                result.error("SETTINGS_FAILED", error.message, null)
                            }
                        } else {
                            result.success(true)
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val file = File(path)
                            if (!file.exists()) {
                                result.error("NOT_FOUND", "APK file not found", null)
                                return@setMethodCallHandler
                            }
                            val apkUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                file,
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(
                                    apkUri,
                                    "application/vnd.android.package-archive",
                                )
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (error: Throwable) {
                            result.error("INSTALL_FAILED", error.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_LOCK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canAuthenticate" -> result.success(canAuthenticateBiometrics())
                    "authenticate" -> {
                        val title = call.argument<String>("title") ?: "Unlock det"
                        val cancel = call.argument<String>("cancel") ?: "Cancel"
                        launchBiometricPrompt(title, cancel, result)
                    }
                    else -> result.notImplemented()
                }
            }

        shareChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SHARE_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePendingShare" -> {
                        val payload = pendingSharePayload
                        pendingSharePayload = null
                        result.success(payload)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        networkChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NETWORK_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkStatus" -> result.success(currentNetworkStatus())
                    else -> result.notImplemented()
                }
            }
        }
        registerNetworkMonitor()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, QR_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scan" -> handleQrScanRequest(result)
                    else -> result.notImplemented()
                }
            }

        shortcutsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SHORTCUTS_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePendingRoom" -> {
                        val roomId = pendingShortcutRoomId
                        pendingShortcutRoomId = null
                        result.success(roomId)
                    }
                    "publishConversations" -> {
                        @Suppress("UNCHECKED_CAST")
                        val items = call.arguments as? List<Map<String, Any?>> ?: emptyList()
                        publishConversationShortcuts(items)
                        result.success(true)
                    }
                    "pushConversation" -> {
                        @Suppress("UNCHECKED_CAST")
                        val item = call.arguments as? Map<String, Any?>
                        if (item != null) {
                            pushConversationShortcut(item)
                        }
                        result.success(true)
                    }
                    "clearConversations" -> {
                        try {
                            ShortcutManagerCompat.removeAllDynamicShortcuts(this)
                        } catch (_: Throwable) {
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun canAuthenticateBiometrics(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val mgr = getSystemService(BiometricManager::class.java) ?: return false
            val status = mgr.canAuthenticate(
                BiometricManager.Authenticators.BIOMETRIC_STRONG or
                    BiometricManager.Authenticators.BIOMETRIC_WEAK,
            )
            return status == BiometricManager.BIOMETRIC_SUCCESS
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val mgr = getSystemService(BiometricManager::class.java) ?: return false
            @Suppress("DEPRECATION")
            return mgr.canAuthenticate() == BiometricManager.BIOMETRIC_SUCCESS
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            return packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
        }
        return false
    }

    private fun launchBiometricPrompt(
        title: String,
        cancelLabel: String,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || !canAuthenticateBiometrics()) {
            result.success(false)
            return
        }
        var replied = false
        val replyOnce: (Boolean) -> Unit = { ok ->
            if (!replied) {
                replied = true
                runOnUiThread { result.success(ok) }
            }
        }
        try {
            val prompt = BiometricPrompt.Builder(this)
                .setTitle(title)
                .setNegativeButton(cancelLabel, mainExecutor) { _, _ -> replyOnce(false) }
                .build()
            val cancellation = CancellationSignal()
            prompt.authenticate(
                cancellation,
                mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(
                        authResult: BiometricPrompt.AuthenticationResult?,
                    ) {
                        replyOnce(true)
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                        replyOnce(false)
                    }
                },
            )
        } catch (_: Throwable) {
            replyOnce(false)
        }
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
        val targetRoomId = intent.getStringExtra(ShortcutManagerCompat.EXTRA_SHORTCUT_ID)
            ?: intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)
        val uris = mutableListOf<Uri>()
        if (action == Intent.ACTION_SEND) {
            val streamUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (streamUri != null) uris.add(streamUri)
        } else {
            val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            if (list != null) uris.addAll(list)
        }

        if (sharedText.isNullOrEmpty() && uris.isEmpty()) return

        Thread {
            val files = mutableListOf<Map<String, Any?>>()
            for ((index, uri) in uris.withIndex()) {
                try {
                    val mimeType = contentResolver.getType(uri) ?: intent.type
                    val displayName = resolveDisplayName(uri, mimeType, index)
                    val safeTail = displayName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                    val tempFile = File(cacheDir, "det_share_${UUID.randomUUID()}_$safeTail")
                    contentResolver.openInputStream(uri)?.use { input ->
                        tempFile.outputStream().use { output -> input.copyTo(output) }
                    } ?: continue
                    files.add(
                        mapOf(
                            "path" to tempFile.absolutePath,
                            "name" to displayName,
                            "mimeType" to mimeType,
                        ),
                    )
                } catch (_: Throwable) {
                    // Skip unreadable stream entries and keep remaining shared items.
                }
            }
            if (sharedText.isNullOrEmpty() && files.isEmpty()) return@Thread
            val payload = mapOf<String, Any?>(
                "text" to sharedText,
                "files" to files,
                "targetRoomId" to targetRoomId,
            )
            runOnUiThread {
                val channel = shareChannel
                if (channel != null) {
                    channel.invokeMethod("onShare", payload)
                } else {
                    pendingSharePayload = payload
                }
            }
        }.start()
    }

    private fun handleShortcutIntent(intent: Intent?) {
        if (intent == null) return
        if (intent.action != ACTION_OPEN_ROOM) return
        val roomId = intent.getStringExtra(EXTRA_ROOM_ID)?.trim()
        if (roomId.isNullOrEmpty()) return
        val channel = shortcutsChannel
        if (channel != null) {
            channel.invokeMethod("onOpenRoom", roomId)
        } else {
            pendingShortcutRoomId = roomId
        }
    }

    private fun buildConversationShortcut(
        item: Map<String, Any?>,
        rank: Int,
    ): ShortcutInfoCompat? {
        val roomId = (item["roomId"] as? String)?.trim() ?: return null
        if (roomId.isEmpty()) return null
        val name = (item["name"] as? String)?.trim().takeUnless { it.isNullOrEmpty() } ?: roomId
        val avatarBytes = item["avatarBytes"] as? ByteArray
        val icon = buildShortcutIcon(name, roomId, avatarBytes)
        val person = Person.Builder()
            .setKey(roomId)
            .setName(name)
            .setIcon(icon)
            .setImportant(true)
            .build()
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            action = ACTION_OPEN_ROOM
            putExtra(EXTRA_ROOM_ID, roomId)
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        return ShortcutInfoCompat.Builder(this, roomId)
            .setShortLabel(name)
            .setLongLabel(name)
            .setIcon(icon)
            .setPerson(person)
            .setLongLived(true)
            .setRank(rank)
            .setCategories(setOf(SHARE_TARGET_CATEGORY))
            .setIntent(launchIntent)
            .build()
    }

    private fun publishConversationShortcuts(items: List<Map<String, Any?>>) {
        try {
            val maxCount = ShortcutManagerCompat.getMaxShortcutCountPerActivity(this)
                .coerceIn(1, 4)
            val shortcuts = items.take(maxCount).mapIndexedNotNull { index, item ->
                buildConversationShortcut(item, index)
            }
            if (shortcuts.isEmpty()) {
                ShortcutManagerCompat.removeAllDynamicShortcuts(this)
                return
            }
            ShortcutManagerCompat.setDynamicShortcuts(this, shortcuts)
        } catch (_: Throwable) {
            // Best effort launcher shortcuts.
        }
    }

    private fun pushConversationShortcut(item: Map<String, Any?>) {
        try {
            val shortcut = buildConversationShortcut(item, 0) ?: return
            ShortcutManagerCompat.pushDynamicShortcut(this, shortcut)
        } catch (_: Throwable) {
            // Best effort conversation shortcut registration.
        }
    }

    private fun buildShortcutIcon(
        name: String,
        seed: String,
        avatarBytes: ByteArray?,
    ): IconCompat {
        val size = 192
        val decoded = if (avatarBytes != null && avatarBytes.isNotEmpty()) {
            try {
                BitmapFactory.decodeByteArray(avatarBytes, 0, avatarBytes.size)
            } catch (_: Throwable) {
                null
            }
        } else {
            null
        }

        val output = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        if (decoded != null) {
            val srcSize = minOf(decoded.width, decoded.height)
            val left = (decoded.width - srcSize) / 2
            val top = (decoded.height - srcSize) / 2
            val srcRect = Rect(left, top, left + srcSize, top + srcSize)
            val dstRect = RectF(0f, 0f, size.toFloat(), size.toFloat())
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            canvas.drawBitmap(decoded, srcRect, dstRect, paint)
            decoded.recycle()
            return IconCompat.createWithAdaptiveBitmap(output)
        }

        val palette = intArrayOf(
            Color.parseColor("#4C6B00"),
            Color.parseColor("#2E6B5E"),
            Color.parseColor("#3B5D8F"),
            Color.parseColor("#7A5182"),
            Color.parseColor("#9C5A2B"),
            Color.parseColor("#546E3C"),
        )
        val bgColor = palette[(seed.hashCode() and 0x7fffffff) % palette.size]
        canvas.drawColor(bgColor)
        val initial = name.trim().firstOrNull()?.uppercaseChar()?.toString() ?: "D"
        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = size * 0.42f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            textAlign = Paint.Align.CENTER
        }
        val fm = textPaint.fontMetrics
        val centerY = size / 2f - (fm.ascent + fm.descent) / 2f
        canvas.drawText(initial, size / 2f, centerY, textPaint)
        return IconCompat.createWithAdaptiveBitmap(output)
    }

    override fun onDestroy() {
        unregisterNetworkMonitor()
        stopIncomingRingtone()
        stopVoiceInternal(deleteFile = true)
        super.onDestroy()
    }

    private fun startIncomingRingtone() {
        try {
            val audioManager = getSystemService(AudioManager::class.java)
            if (audioManager != null && audioManager.ringerMode != AudioManager.RINGER_MODE_NORMAL) {
                return
            }
            stopIncomingRingtone()
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE) ?: return
            val ringtone = RingtoneManager.getRingtone(applicationContext, uri) ?: return
            ringtone.audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                ringtone.isLooping = true
            }
            ringtone.play()
            activeRingtone = ringtone
        } catch (_: Throwable) {
            // Best effort ringtone.
        }
    }

    private fun stopIncomingRingtone() {
        try {
            activeRingtone?.stop()
        } catch (_: Throwable) {
        } finally {
            activeRingtone = null
        }
    }

    private fun currentNetworkStatus(lostNetwork: Network? = null): Map<String, Any?> {
        val cm = getSystemService(ConnectivityManager::class.java)
            ?: return mapOf(
                "online" to true,
                "validated" to true,
                "transport" to "unknown",
                "networkId" to "",
            )
        val network = cm.activeNetwork
        if (network == null || (lostNetwork != null && network == lostNetwork)) {
            return mapOf(
                "online" to false,
                "validated" to false,
                "transport" to "none",
                "networkId" to "",
            )
        }
        val caps = cm.getNetworkCapabilities(network)
            ?: return mapOf(
                "online" to false,
                "validated" to false,
                "transport" to "none",
                "networkId" to "",
            )
        val online = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        val validated = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        } else {
            online
        }
        val transport = resolveTransport(caps)
        return mapOf(
            "online" to online,
            "validated" to validated,
            "transport" to transport,
            "networkId" to network.networkHandle.toString(),
        )
    }

    private fun resolveTransport(caps: NetworkCapabilities): String {
        return when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            else -> "other"
        }
    }

    private fun emitNetworkStatus(status: Map<String, Any?>) {
        val key =
            "${status["online"]}|${status["validated"]}|${status["transport"]}|${status["networkId"]}"
        if (key == lastNetworkKey) return
        lastNetworkKey = key
        runOnUiThread {
            networkChannel?.invokeMethod("onNetworkChanged", status)
        }
    }

    private fun registerNetworkMonitor() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        unregisterNetworkMonitor()
        val cm = getSystemService(ConnectivityManager::class.java) ?: return
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                emitNetworkStatus(currentNetworkStatus())
            }

            override fun onLost(network: Network) {
                emitNetworkStatus(currentNetworkStatus(lostNetwork = network))
            }

            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities,
            ) {
                emitNetworkStatus(currentNetworkStatus())
            }
        }
        try {
            cm.registerDefaultNetworkCallback(callback)
            networkCallback = callback
            lastNetworkKey = null
            emitNetworkStatus(currentNetworkStatus())
        } catch (_: Throwable) {
            // Ignore on restricted environments without network callback support.
        }
    }

    private fun unregisterNetworkMonitor() {
        val callback = networkCallback ?: return
        networkCallback = null
        try {
            val cm = getSystemService(ConnectivityManager::class.java)
            cm?.unregisterNetworkCallback(callback)
        } catch (_: Throwable) {
            // Already unregistered.
        }
    }

    private fun handleVoiceStart(result: MethodChannel.Result) {
        if (mediaRecorder != null || pendingVoiceStartResult != null) {
            result.error("BUSY", "Voice recorder already active", null)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED
        ) {
            pendingVoiceStartResult = result
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_RECORD_AUDIO)
            return
        }
        startVoiceRecorderNow(result)
    }

    private fun handleCallPermissionsRequest(video: Boolean, result: MethodChannel.Result) {
        if (pendingCallPermResult != null) {
            result.error("BUSY", "Permission request already in progress", null)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            result.success(true)
            return
        }
        val needed = mutableListOf<String>()
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.RECORD_AUDIO)
        }
        if (video && checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.CAMERA)
        }
        if (needed.isEmpty()) {
            result.success(true)
            return
        }
        pendingCallPermResult = result
        requestPermissions(needed.toTypedArray(), REQUEST_CALL_PERMISSIONS)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == REQUEST_RECORD_AUDIO) {
            val callback = pendingVoiceStartResult
            pendingVoiceStartResult = null
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            if (granted && callback != null) {
                startVoiceRecorderNow(callback)
            } else {
                callback?.error("PERMISSION_DENIED", "Microphone permission denied", null)
            }
            return
        }
        if (requestCode == REQUEST_CALL_PERMISSIONS) {
            val callback = pendingCallPermResult
            pendingCallPermResult = null
            val allGranted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            callback?.success(allGranted)
            return
        }
        if (requestCode == REQUEST_QR_CAMERA) {
            val callback = pendingQrResult
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            if (granted && callback != null) {
                launchQrScannerActivity()
            } else {
                pendingQrResult = null
                callback?.error("PERMISSION_DENIED", "Camera permission denied", null)
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun startVoiceRecorderNow(result: MethodChannel.Result) {
        val outputFile = File(cacheDir, "det_voice_${UUID.randomUUID()}.m4a")
        val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(this)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }
        try {
            recorder.setAudioSource(MediaRecorder.AudioSource.MIC)
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            recorder.setAudioSamplingRate(44100)
            recorder.setAudioEncodingBitRate(64000)
            recorder.setOutputFile(outputFile.absolutePath)
            recorder.prepare()
            recorder.start()
            mediaRecorder = recorder
            voiceFile = outputFile
            voiceStartElapsedMs = SystemClock.elapsedRealtime()
            waveformSamples.clear()
            mainHandler.postDelayed(amplitudePoller, 120L)
            result.success(true)
        } catch (error: Throwable) {
            try {
                recorder.release()
            } catch (_: Throwable) {
            }
            outputFile.delete()
            result.error("RECORD_FAILED", error.message, null)
        }
    }

    private fun handleVoiceStop(result: MethodChannel.Result) {
        val file = voiceFile
        val started = voiceStartElapsedMs
        if (mediaRecorder == null || file == null) {
            result.success(null)
            return
        }
        val durationMs = (SystemClock.elapsedRealtime() - started).coerceAtLeast(250L)
        val rawSamples = waveformSamples.toList()
        stopVoiceInternal(deleteFile = false)
        if (!file.exists() || file.length() <= 0L) {
            file.delete()
            result.success(null)
            return
        }
        val downsampled = downsampleWaveform(rawSamples, MAX_WAVEFORM_SAMPLES)
        result.success(
            mapOf(
                "path" to file.absolutePath,
                "name" to "voice.m4a",
                "mimeType" to "audio/mp4",
                "durationMs" to durationMs.toInt(),
                "waveform" to downsampled,
            ),
        )
    }

    private fun stopVoiceInternal(deleteFile: Boolean) {
        mainHandler.removeCallbacks(amplitudePoller)
        val recorder = mediaRecorder
        mediaRecorder = null
        if (recorder != null) {
            try {
                recorder.stop()
            } catch (_: Throwable) {
            }
            try {
                recorder.release()
            } catch (_: Throwable) {
            }
        }
        val file = voiceFile
        voiceFile = null
        if (deleteFile && file != null) {
            file.delete()
        }
        waveformSamples.clear()
    }

    private fun downsampleWaveform(samples: List<Int>, maxCount: Int): List<Int> {
        if (samples.isEmpty()) return emptyList()
        if (samples.size <= maxCount) return samples
        val step = samples.size.toDouble() / maxCount.toDouble()
        val out = ArrayList<Int>(maxCount)
        for (i in 0 until maxCount) {
            val idx = (i * step).toInt().coerceIn(0, samples.lastIndex)
            out.add(samples[idx])
        }
        return out
    }

    private fun supportsPhotoPicker(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 2)
    }

    private fun launchPhotoPicker(allowMultiple: Boolean) {
        val intent = if (supportsPhotoPicker()) {
            Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                type = "image/*"
                if (allowMultiple) {
                    val maxLimit = try {
                        minOf(MAX_PICK_IMAGES, MediaStore.getPickImagesMaxLimit())
                    } catch (_: Throwable) {
                        MAX_PICK_IMAGES
                    }
                    if (maxLimit > 1) {
                        putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, maxLimit)
                    }
                }
            }
        } else {
            null
        }

        val resolvedIntent = if (intent != null && intent.resolveActivity(packageManager) != null) {
            intent
        } else {
            Intent(Intent.ACTION_GET_CONTENT).apply {
                type = "image/*"
                if (allowMultiple) {
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                }
                addCategory(Intent.CATEGORY_OPENABLE)
            }
        }

        try {
            @Suppress("DEPRECATION")
            startActivityForResult(resolvedIntent, REQUEST_PICK_IMAGES)
        } catch (error: Throwable) {
            val callback = pendingPickResult
            pendingPickResult = null
            callback?.error("PICK_FAILED", error.message, null)
        }
    }

    @Suppress("DEPRECATION")
    private fun handleQrScanRequest(result: MethodChannel.Result) {
        if (pendingQrResult != null) {
            result.error("BUSY", "QR scan already in progress", null)
            return
        }
        pendingQrResult = result
        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            launchQrScannerActivity()
        } else {
            requestPermissions(arrayOf(Manifest.permission.CAMERA), REQUEST_QR_CAMERA)
        }
    }

    private fun launchQrScannerActivity() {
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(Intent(this, QrScannerActivity::class.java), REQUEST_SCAN_QR)
        } catch (error: Throwable) {
            val callback = pendingQrResult
            pendingQrResult = null
            callback?.error("QR_LAUNCH_FAILED", error.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_SCAN_QR) {
            val callback = pendingQrResult
            pendingQrResult = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                callback?.success(null)
                return
            }
            callback?.success(
                mapOf<String, Any?>(
                    "text" to data.getStringExtra(QrScannerActivity.EXTRA_QR_TEXT),
                    "rawBytes" to data.getByteArrayExtra(QrScannerActivity.EXTRA_QR_RAW_BYTES),
                ),
            )
            return
        }
        if (requestCode != REQUEST_PICK_IMAGES) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }

        val callback = pendingPickResult ?: return
        pendingPickResult = null

        if (resultCode != Activity.RESULT_OK || data == null) {
            callback.success(emptyList<Map<String, Any?>>())
            return
        }

        val uris = mutableListOf<Uri>()
        val clip = data.clipData
        if (clip != null && clip.itemCount > 0) {
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i)?.uri?.let { uris.add(it) }
            }
        } else {
            data.data?.let { uris.add(it) }
        }

        if (uris.isEmpty()) {
            callback.success(emptyList<Map<String, Any?>>())
            return
        }

        // Copy full original bytes to cacheDir off the main thread so large
        // multi-megabyte photos never hit Android's 1MB Binder transaction limit
        // and are never re-encoded or compressed.
        Thread {
            val items = mutableListOf<Map<String, Any?>>()
            var failure: Throwable? = null
            try {
                for ((index, uri) in uris.withIndex()) {
                    val mimeType = contentResolver.getType(uri)
                    val displayName = resolveDisplayName(uri, mimeType, index)
                    val safeTail = displayName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                    val tempFile = File(cacheDir, "det_pick_${UUID.randomUUID()}_$safeTail")
                    contentResolver.openInputStream(uri)?.use { input ->
                        tempFile.outputStream().use { output ->
                            input.copyTo(output)
                        }
                    } ?: continue
                    items.add(
                        mapOf(
                            "path" to tempFile.absolutePath,
                            "name" to displayName,
                            "mimeType" to mimeType,
                        ),
                    )
                }
            } catch (error: Throwable) {
                failure = error
            }
            runOnUiThread {
                val err = failure
                if (err != null && items.isEmpty()) {
                    callback.error("READ_FAILED", err.message, null)
                } else {
                    callback.success(items)
                }
            }
        }.start()
    }

    private fun resolveDisplayName(uri: Uri, mimeType: String?, index: Int): String {
        try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val col = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (col >= 0) {
                        val name = cursor.getString(col)?.trim()
                        if (!name.isNullOrEmpty()) return name
                    }
                }
            }
        } catch (_: Throwable) {
            // Fall back to synthesized name below.
        }
        val ext = mimeType?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
            ?.takeIf { it.isNotBlank() }
            ?: "jpg"
        return "photo_${index + 1}.$ext"
    }

    private fun saveToPublicStorage(
        sourcePath: String,
        displayName: String,
        rawMimeType: String?,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(null)
            return
        }
        Thread {
            val sourceFile = File(sourcePath)
            if (!sourceFile.exists()) {
                mainHandler.post {
                    result.error("NOT_FOUND", "Source file missing", null)
                }
                return@Thread
            }
            try {
                val mime = rawMimeType?.takeIf { it.isNotBlank() }
                    ?: "application/octet-stream"
                val (collection, relativeDir, labelPrefix) = when {
                    mime.startsWith("image/") -> Triple(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        "${Environment.DIRECTORY_PICTURES}/det",
                        "Pictures/det",
                    )
                    mime.startsWith("video/") -> Triple(
                        MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                        "${Environment.DIRECTORY_MOVIES}/det",
                        "Movies/det",
                    )
                    else -> Triple(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                        "${Environment.DIRECTORY_DOWNLOADS}/det",
                        "Download/det",
                    )
                }
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relativeDir)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val uri = contentResolver.insert(collection, values)
                    ?: throw IllegalStateException("MediaStore insert returned null")
                try {
                    contentResolver.openOutputStream(uri)?.use { out ->
                        sourceFile.inputStream().use { input ->
                            input.copyTo(out)
                        }
                    } ?: throw IllegalStateException("Failed to open MediaStore output stream")
                    val ready = ContentValues().apply {
                        put(MediaStore.MediaColumns.IS_PENDING, 0)
                    }
                    contentResolver.update(uri, ready, null, null)
                } catch (copyError: Throwable) {
                    try {
                        contentResolver.delete(uri, null, null)
                    } catch (_: Throwable) {}
                    throw copyError
                }
                mainHandler.post {
                    result.success("$labelPrefix/$displayName")
                }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error("SAVE_FAILED", error.message, null)
                }
            }
        }.start()
    }
}
