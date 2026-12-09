package top.vaaandark.det

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.ext.SdkExtensions
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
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
        private const val REQUEST_PICK_IMAGES = 0x4445
        private const val REQUEST_RECORD_AUDIO = 0x4446
        private const val REQUEST_CALL_PERMISSIONS = 0x4447
        private const val MAX_PICK_IMAGES = 20
        private const val MAX_WAVEFORM_SAMPLES = 64
    }

    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingVoiceStartResult: MethodChannel.Result? = null
    private var pendingCallPermResult: MethodChannel.Result? = null

    private var mediaRecorder: MediaRecorder? = null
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
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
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
    }

    override fun onDestroy() {
        stopVoiceInternal(deleteFile = true)
        super.onDestroy()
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
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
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
                if (failure != null && items.isEmpty()) {
                    callback.error("READ_FAILED", failure?.message, null)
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
}
