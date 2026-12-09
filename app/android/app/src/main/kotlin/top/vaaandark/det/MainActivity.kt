package top.vaaandark.det

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.ext.SdkExtensions
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    companion object {
        private const val MEDIA_CHANNEL = "top.vaaandark.det/media_picker"
        private const val REQUEST_PICK_IMAGES = 0x4445
        private const val MAX_PICK_IMAGES = 20
    }

    private var pendingPickResult: MethodChannel.Result? = null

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
