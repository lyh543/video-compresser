package com.videocompressor.video_compressor

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ComponentName
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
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

                    "openWith" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("bad_args", "path is required", null)
                            return@setMethodCallHandler
                        }
                        result.success(openWith(path))
                    }

                    "openDirectory" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("bad_args", "path is required", null)
                            return@setMethodCallHandler
                        }
                        result.success(openDirectory(path))
                    }

                    "shareVideos" -> {
                        val paths = call.argument<List<*>>("paths")
                            ?.filterIsInstance<String>()
                            ?: emptyList()
                        if (paths.isEmpty()) {
                            result.error("bad_args", "paths is required", null)
                            return@setMethodCallHandler
                        }
                        result.success(shareVideos(paths))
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

                    "videoCodecSupport" -> {
                        result.success(readVideoCodecSupport())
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
     * Reports whether MediaCodec exposes hardware-accelerated HEVC codecs.
     * The app falls back to software codecs unless both sides are available.
     */
    private fun readVideoCodecSupport(): Map<String, Any?> {
        var hardwareEncoder = false
        var hardwareDecoder = false
        try {
            val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            for (codec in codecs) {
                if (!codec.supportedTypes.contains("video/hevc")) continue
                val hardware = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    codec.isHardwareAccelerated
                } else {
                    !isSoftwareCodec(codec.name)
                }
                if (!hardware) continue
                if (codec.isEncoder) hardwareEncoder = true else hardwareDecoder = true
            }
        } catch (_: Exception) {
            // A failed probe is handled as software-only by the Dart side.
        }
        return mapOf(
            "hardwareHevcEncoder" to hardwareEncoder,
            "hardwareHevcDecoder" to hardwareDecoder,
        )
    }

    private fun isSoftwareCodec(name: String): Boolean {
        val lower = name.lowercase()
        return lower.startsWith("omx.google.") ||
            lower.startsWith("c2.android.") ||
            lower.contains(".sw.")
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun fileProviderUri(file: File): Uri? {
        return try {
            FileProvider.getUriForFile(
                this,
                "${applicationContext.packageName}.fileprovider",
                file,
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun mimeTypeFor(file: File): String {
        val extension = file.extension.lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
            ?: "video/*"
    }

    private fun openWith(path: String): Boolean {
        val file = File(path)
        if (!file.isFile) return false
        val uri = fileProviderUri(file) ?: return false
        val viewIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeTypeFor(file))
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            clipData = ClipData.newUri(contentResolver, file.name, uri)
        }
        if (viewIntent.resolveActivity(packageManager) == null) return false
        val chooser = Intent.createChooser(viewIntent, "打开方式").apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            startActivity(chooser)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun openDirectory(path: String): Boolean {
        val directory = File(path).parentFile
        if (directory == null || !directory.isDirectory) return false
        val uri = documentUriFor(directory) ?: return false
        val intents = listOf(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR)
            },
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "resource/folder")
            },
        )
        // DocumentsUI understands the document URI and lands in the exact
        // folder. Third-party file managers may claim the same intent but
        // ignore the path (Solid Explorer opens its own start page), so try
        // the system file manager first and fall back to any handler.
        for (intent in intents) {
            val documentsUi = documentsUiIntentFor(intent) ?: continue
            try {
                startActivity(documentsUi)
                return true
            } catch (_: Exception) {
                // Try the next candidate.
            }
        }
        for (intent in intents) {
            if (intent.resolveActivity(packageManager) == null) continue
            try {
                startActivity(intent)
                return true
            } catch (_: Exception) {
                // Try the next MIME type.
            }
        }
        return false
    }

    private fun documentsUiIntentFor(intent: Intent): Intent? {
        val handlers = packageManager.queryIntentActivities(
            intent,
            PackageManager.MATCH_DEFAULT_ONLY,
        )
        val handler = handlers.firstOrNull { info ->
            val packageName = info.activityInfo.packageName.lowercase()
            packageName.contains("documentsui")
        } ?: return null
        val target = Intent(intent).apply {
            component = ComponentName(
                handler.activityInfo.packageName,
                handler.activityInfo.name,
            )
        }
        return target
    }

    /**
     * Maps a folder under external storage to the document URI served by
     * Android's external storage DocumentsProvider, which is what the system
     * file manager accepts when asked to open a directory.
     */
    private fun documentUriFor(directory: File): Uri? {
        val path = try {
            directory.canonicalPath
        } catch (_: Exception) {
            directory.absolutePath
        }
        val primary = Environment.getExternalStorageDirectory().absolutePath
        val volumeId: String
        val relative: String
        when {
            path == primary -> {
                volumeId = "primary"
                relative = ""
            }

            path.startsWith("$primary${File.separator}") -> {
                volumeId = "primary"
                relative = path.substring(primary.length + 1)
            }

            path.startsWith("/storage/") -> {
                val rest = path.removePrefix("/storage/")
                val slash = rest.indexOf('/')
                if (slash <= 0) return null
                val volume = rest.substring(0, slash)
                if (volume == "emulated" || volume == "self") return null
                volumeId = volume
                relative = rest.substring(slash + 1)
            }

            else -> return null
        }
        val documentId = if (relative.isEmpty()) volumeId else "$volumeId:$relative"
        return try {
            DocumentsContract.buildDocumentUri(
                "com.android.externalstorage.documents",
                documentId,
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun shareVideos(paths: List<String>): Boolean {
        val files = paths.map(::File).filter { it.isFile }
        if (files.isEmpty()) return false
        val uris = files.mapNotNull(::fileProviderUri)
        if (uris.isEmpty()) return false
        val mimeTypes = files.map(::mimeTypeFor).toSet()
        val mimeType = if (mimeTypes.size == 1) mimeTypes.first() else "video/*"
        val clip = ClipData.newUri(contentResolver, "video", uris.first())
        for (index in 1 until uris.size) {
            clip.addItem(ClipData.Item(uris[index]))
        }
        val shareIntent = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).apply {
                type = mimeType
                putExtra(Intent.EXTRA_STREAM, uris.first())
            }
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                type = mimeType
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
            }
        }
        shareIntent.clipData = clip
        shareIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val chooser = Intent.createChooser(shareIntent, "分享").apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            startActivity(chooser)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: Exception) {
            false
        }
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
        var frameCount: Long? = null
        var captureFrameRate: Double? = null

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
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                frameCount = retriever.extractMetadata(
                    MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT
                )?.toLongOrNull()?.takeIf { it > 0 }
            }
            captureFrameRate = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE
            )?.toDoubleOrNull()?.takeIf { it > 0.0 }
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
        var frameRate: Double? = null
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
                    if (frameRate == null) {
                        frameRate = readFormatFrameRate(format)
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

        if (frameCount != null && duration > 0) {
            val average = frameCount!!.toDouble() * 1000.0 / duration.toDouble()
            if (average > 0.0) frameRate = average
        } else if ((frameRate == null || frameRate!! <= 0.0) && captureFrameRate != null) {
            frameRate = captureFrameRate
        }

        map["durationMs"] = duration
        map["width"] = width
        map["height"] = height
        map["rotation"] = rotation
        map["bitrate"] = bitrate
        map["frameRate"] = frameRate
        map["codec"] = codec
        map["hdr"] = hdr
        map["hasAudio"] = hasAudio
        return map
    }

    private fun readFormatFrameRate(format: MediaFormat): Double? {
        if (!format.containsKey(MediaFormat.KEY_FRAME_RATE)) return null
        return try {
            val rate = format.getInteger(MediaFormat.KEY_FRAME_RATE)
            if (rate > 0) rate.toDouble() else null
        } catch (_: Exception) {
            try {
                val rate = format.getFloat(MediaFormat.KEY_FRAME_RATE)
                if (rate > 0f) rate.toDouble() else null
            } catch (_: Exception) {
                null
            }
        }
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
