package com.videocompressor.video_compressor

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private val channelName = "video_compressor/native"
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var pendingOpenStatus = false
    private var lastSystemCpuTotal = -1L
    private var lastSystemCpuIdle = -1L
    private var lastProcessCpuMs = -1L
    private var lastProcessCpuAt = -1L
    private var systemCpuReadable = true

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingOpenStatus = intent?.getBooleanExtra("open_status", false) == true
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel!!.setMethodCallHandler { call, result ->
                when (call.method) {
                    "videoMetadata" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("bad_args", "path is required", null)
                            return@setMethodCallHandler
                        }
                        worker.execute {
                            try {
                                val meta = readVideoMetadata(path)
                                mainHandler.post { result.success(meta) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("metadata_failed", e.message, null) }
                            }
                        }
                    }

                    "extractThumbnail" -> {
                        val path = call.argument<String>("path")
                        val width = call.argument<Int>("width") ?: 480
                        if (path.isNullOrEmpty()) {
                            result.error("bad_args", "path is required", null)
                            return@setMethodCallHandler
                        }
                        worker.execute {
                            try {
                                val bytes = extractThumbnail(path, width)
                                if (bytes == null) {
                                    mainHandler.post { result.success(null) }
                                } else {
                                    mainHandler.post { result.success(bytes) }
                                }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("thumbnail_failed", e.message, null) }
                            }
                        }
                    }

                    "refreshMedia" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("bad_args", "path is required", null)
                            return@setMethodCallHandler
                        }
                        refreshMedia(path)
                        result.success(true)
                    }

                    "startService" -> {
                        val title = call.argument<String>("title") ?: "正在转换"
                        val text = call.argument<String>("text") ?: ""
                        val progress = call.argument<Int>("progress") ?: 0
                        startConversionService(title, text, progress)
                        result.success(true)
                    }

                    "updateService" -> {
                        val title = call.argument<String>("title") ?: "正在转换"
                        val text = call.argument<String>("text") ?: ""
                        val progress = call.argument<Int>("progress") ?: 0
                        updateConversionService(title, text, progress)
                        result.success(true)
                    }

                    "stopService" -> {
                        stopService(Intent(this, ConversionService::class.java))
                        result.success(true)
                    }

                    "notificationPermission" -> {
                        result.success(hasNotificationPermission())
                    }

                    "gpuUsage" -> {
                        result.success(readGpuUsage())
                    }

                    "cpuUsage" -> {
                        result.success(readCpuUsage())
                    }

                    "resetCpuUsage" -> {
                        lastSystemCpuTotal = -1L
                        lastSystemCpuIdle = -1L
                        lastProcessCpuMs = -1L
                        lastProcessCpuAt = -1L
                        result.success(true)
                    }

                    "consumeOpenStatus" -> {
                        val value = pendingOpenStatus
                        pendingOpenStatus = false
                        result.success(value)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra("open_status", false)) {
            try {
                channel?.invokeMethod("openStatusTab", null)
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Best-effort GPU utilisation. Android exposes no public API for this;
     * vendor sysfs nodes are only readable on some devices (often root only).
     * Everything is caught so an unavailable node simply returns unsupported.
     */
    /**
     * Android 12+ denies /proc/stat to apps on many devices, so this falls
     * back to the CPU time of our own process. Both scopes are reported so the
     * UI can label the value honestly.
     */
    private fun readCpuUsage(): Map<String, Any?> {
        if (systemCpuReadable) {
            try {
                val line = File("/proc/stat").useLines { lines ->
                    lines.firstOrNull { it.startsWith("cpu ") }
                }
                if (line != null) {
                    val values = line.trim().split(Regex("\\s+"))
                        .drop(1)
                        .mapNotNull { it.toLongOrNull() }
                    if (values.size >= 4) {
                        val idle = values[3] + (if (values.size > 4) values[4] else 0L)
                        val total = values.sum()
                        val previousTotal = lastSystemCpuTotal
                        val previousIdle = lastSystemCpuIdle
                        lastSystemCpuTotal = total
                        lastSystemCpuIdle = idle
                        if (previousTotal >= 0 && total > previousTotal) {
                            val usage = (total - previousTotal - (idle - previousIdle)).toDouble() /
                                (total - previousTotal) * 100.0
                            return mapOf(
                                "percent" to usage.coerceIn(0.0, 100.0),
                                "scope" to "system",
                            )
                        }
                        return mapOf("percent" to null, "scope" to "system")
                    }
                }
            } catch (_: Exception) {
                systemCpuReadable = false
            }
        }

        val cpuMs = android.os.Process.getElapsedCpuTime()
        val now = SystemClock.elapsedRealtime()
        val previousMs = lastProcessCpuMs
        val previousAt = lastProcessCpuAt
        lastProcessCpuMs = cpuMs
        lastProcessCpuAt = now
        if (previousMs >= 0 && now > previousAt) {
            val cores = Runtime.getRuntime().availableProcessors().coerceAtLeast(1)
            val usage = (cpuMs - previousMs).toDouble() / ((now - previousAt) * cores) * 100.0
            return mapOf(
                "percent" to usage.coerceIn(0.0, 100.0),
                "scope" to "app",
            )
        }
        return mapOf("percent" to null, "scope" to "app")
    }

    private fun readGpuUsage(): Map<String, Any?> {
        val paths = listOf(
            "/sys/class/kgsl/kgsl-3d0/gpu_busy_percentage",
            "/sys/class/kgsl/kgsl-3d0/gpubusy",
            "/sys/class/kgsl/kgsl-3d0/gpu_utilization",
            "/sys/class/kgsl/kgsl-3d0/devfreq/gpu_load",
            "/sys/class/misc/mali0/device/utilisation",
            "/sys/class/misc/mali0/device/gpu_utilisation",
            "/sys/kernel/gpu/gpu_busy",
            "/sys/kernel/gpu/gpu_utilization",
            "/sys/class/devfreq/gpu/load",
            "/sys/devices/platform/gpu/utilisation",
            "/sys/devices/platform/mali.0/utilisation",
            "/sys/devices/platform/ff9a0000.gpu/utilisation",
        )
        for (path in paths) {
            val raw = try {
                File(path).readText()
            } catch (_: Exception) {
                continue
            }
            val percent = parseGpuPercent(raw) ?: continue
            return mapOf("supported" to true, "percent" to percent, "source" to path)
        }
        return mapOf("supported" to false, "percent" to null, "source" to null)
    }

    private fun parseGpuPercent(raw: String): Double? {
        val text = raw.trim()
        if (text.isEmpty()) return null

        val single = text.removeSuffix("%").trim().toDoubleOrNull()
        if (single != null && single in 0.0..100.0) return single

        // kgsl gpubusy exposes cumulative "busy total" counters.
        val parts = text.split(Regex("\\s+"))
        if (parts.size >= 2) {
            val busy = parts[0].toDoubleOrNull()
            val total = parts[1].toDoubleOrNull()
            if (busy != null && total != null && total > 0) {
                return (busy / total * 100.0).coerceIn(0.0, 100.0)
            }
        }
        return null
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun startConversionService(title: String, text: String, progress: Int) {
        val intent = Intent(this, ConversionService::class.java).apply {
            action = ConversionService.ACTION_START
            putExtra(ConversionService.EXTRA_TITLE, title)
            putExtra(ConversionService.EXTRA_TEXT, text)
            putExtra(ConversionService.EXTRA_PROGRESS, progress)
        }
        if (ConversionService.isRunning) {
            startService(intent)
        } else {
            ContextCompat.startForegroundService(this, intent)
        }
    }

    private fun updateConversionService(title: String, text: String, progress: Int) {
        val intent = Intent(this, ConversionService::class.java).apply {
            action = ConversionService.ACTION_UPDATE
            putExtra(ConversionService.EXTRA_TITLE, title)
            putExtra(ConversionService.EXTRA_TEXT, text)
            putExtra(ConversionService.EXTRA_PROGRESS, progress)
        }
        if (ConversionService.isRunning) {
            startService(intent)
        } else {
            ContextCompat.startForegroundService(this, intent)
        }
    }

    private fun readVideoMetadata(path: String): Map<String, Any?> {
        val map = HashMap<String, Any?>()
        var duration = 0L
        var rotation = 0
        var retrieverWidth = 0
        var retrieverHeight = 0

        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
            rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                ?.toIntOrNull() ?: 0
            retrieverWidth = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull() ?: 0
            retrieverHeight = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull() ?: 0
        } catch (_: Exception) {
            // ignore and rely on MediaExtractor below
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }

        var width = retrieverWidth
        var height = retrieverHeight
        var bitrate: Int? = null
        var codec: String? = null
        var hdr = false
        var hasAudio = false

        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") && codec == null) {
                    codec = mime
                    if (width <= 0 && format.containsKey(MediaFormat.KEY_WIDTH)) {
                        width = format.getInteger(MediaFormat.KEY_WIDTH)
                    }
                    if (height <= 0 && format.containsKey(MediaFormat.KEY_HEIGHT)) {
                        height = format.getInteger(MediaFormat.KEY_HEIGHT)
                    }
                    if (format.containsKey(MediaFormat.KEY_BIT_RATE)) {
                        bitrate = format.getInteger(MediaFormat.KEY_BIT_RATE)
                    }
                    hdr = detectHdr(format)
                } else if (mime.startsWith("audio/")) {
                    hasAudio = true
                }
            }
        } catch (_: Exception) {
            // ignore
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }

        if (bitrate == null || bitrate!! <= 0) {
            val length = try {
                File(path).length()
            } catch (_: Exception) {
                0L
            }
            if (length > 0 && duration > 0) {
                bitrate = ((length * 8.0) / (duration / 1000.0)).roundToInt()
            }
        }

        map["durationMs"] = duration
        map["width"] = width
        map["height"] = height
        map["rotation"] = rotation
        map["bitrate"] = bitrate
        map["codec"] = codec
        map["hdr"] = hdr
        map["hasAudio"] = hasAudio
        return map
    }

    private fun detectHdr(format: MediaFormat): Boolean {
        var transfer = -1
        var standard = -1
        if (format.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) {
            transfer = format.getInteger(MediaFormat.KEY_COLOR_TRANSFER)
        }
        if (format.containsKey(MediaFormat.KEY_COLOR_STANDARD)) {
            standard = format.getInteger(MediaFormat.KEY_COLOR_STANDARD)
        }
        // COLOR_TRANSFER_ST2084 = 6, COLOR_TRANSFER_HLG = 7,
        // COLOR_STANDARD_BT2020 = 6.
        return transfer == 6 || transfer == 7 || standard == 6
    }

    private fun extractThumbnail(path: String, targetWidth: Int): ByteArray? {
        val retriever = MediaMetadataRetriever()
        var bitmap: Bitmap? = null
        return try {
            retriever.setDataSource(path)
            bitmap = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            if (bitmap == null) {
                null
            } else {
                val maxWidth = targetWidth.coerceAtLeast(160)
                val scale = maxWidth.toFloat() / bitmap!!.width
                val scaled = if (scale < 1f) {
                    Bitmap.createScaledBitmap(
                        bitmap!!,
                        maxWidth,
                        (bitmap!!.height * scale).toInt().coerceAtLeast(1),
                        true,
                    )
                } else {
                    bitmap!!
                }
                val out = ByteArrayOutputStream()
                scaled.compress(Bitmap.CompressFormat.JPEG, 82, out)
                out.toByteArray()
            }
        } catch (_: Exception) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun refreshMedia(path: String) {
        val file = File(path)
        if (!file.exists()) {
            // The file was moved to the app trash. Its MediaStore row still
            // points at the old path, so drop that stale row. Deleting is only
            // safe here because the file is already gone from this path.
            removeMediaStoreEntry(path)
            return
        }

        // IMPORTANT: when the file exists, never call ContentResolver.delete()
        // here. MediaStore deletion removes the underlying file as well, which
        // used to delete the freshly written output (and the restored original).
        val resolver = applicationContext.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DATE_MODIFIED, file.lastModified() / 1000)
            put(MediaStore.MediaColumns.SIZE, file.length())
            put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
            put(MediaStore.MediaColumns.IS_PENDING, 0)
        }
        try {
            val collection = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            val cursor = resolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                "${MediaStore.MediaColumns.DATA}=?",
                arrayOf(path),
                null,
            )
            cursor?.use {
                if (it.moveToFirst()) {
                    val uri = ContentUris.withAppendedId(collection, it.getLong(0))
                    resolver.update(uri, values, null, null)
                }
            }
        } catch (_: Exception) {
            // Row may be owned by another app; the scan below still helps.
        }
        MediaScannerConnection.scanFile(
            applicationContext,
            arrayOf(path),
            arrayOf("video/mp4"),
            null,
        )
    }

    private fun removeMediaStoreEntry(path: String) {
        val resolver = applicationContext.contentResolver
        val collection = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        try {
            val cursor = resolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                "${MediaStore.MediaColumns.DATA}=?",
                arrayOf(path),
                null,
            )
            cursor?.use {
                while (it.moveToNext()) {
                    val uri = ContentUris.withAppendedId(collection, it.getLong(0))
                    try {
                        resolver.delete(uri, null, null)
                    } catch (_: Exception) {
                        // The row may be owned by another app.
                    }
                }
            }
        } catch (_: Exception) {
            // Best-effort cleanup; photo_manager skips missing paths anyway.
        }
    }
}
