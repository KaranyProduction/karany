package com.example.karaoke_anything

import android.Manifest
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ServiceCompat
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The app's screen. It shares audio_service's Flutter engine, which outlives
 * it: a song keeps playing (and processing) after the screen is closed, and
 * Dart may still call these channels then. So the workers below belong to
 * the process, not to one instance of this class, and the channels are set
 * up again by each new instance.
 */
class MainActivity : AudioServiceActivity() {
    private val io get() = Workers.io
    private val youtube get() = Workers.youtube
    private val youtubeSearch get() = Workers.youtubeSearch
    private val covers get() = Workers.covers
    private val youtubeCancelled get() = Workers.youtubeCancelled
    private var audioChannel: MethodChannel? = null
    private var sharedText: String? = null
    private var pendingPermission: MethodChannel.Result? = null
    private var player: MediaPlayer? = null
    private var previewResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val audio = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "karaoke_anything/audio")
        audioChannel = audio
        audio.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeSharedText" -> {
                    result.success(sharedText)
                    sharedText = null
                }
                "scan" -> scanWithPermission(result)
                "preview" -> {
                    val uri = call.argument<String>("uri")?.let(Uri::parse)
                    if (uri?.scheme == "content" && uri.authority == "media") {
                        preview(uri, result)
                    } else {
                        result.error("invalid_audio", null, null)
                    }
                }
                "hash" -> {
                    val uri = call.argument<String>("uri")?.let(Uri::parse)
                    if (uri?.scheme == "content" || uri?.scheme == "file") {
                        hash(uri, result)
                    } else {
                        result.error("invalid_audio", null, null)
                    }
                }
                "saveCover" -> saveCover(
                    call.argument<List<String>>("urls").orEmpty(),
                    call.argument<String>("uri"),
                    call.argument<String>("path").orEmpty(),
                    result
                )
                "artwork" -> {
                    val uri = call.argument<String>("uri")?.let(Uri::parse)
                    if (uri == null) result.success(null) else artwork(uri, result)
                }
                "mediaStopped" -> {
                    // audio_service only asks its service to stop, which it
                    // does not while this screen is bound to it, so the media
                    // notification stayed after the song ended: remove it.
                    // Its service object is not public; proguard-rules.pro
                    // keeps the field's name.
                    val service = try {
                        Class.forName("com.ryanheise.audioservice.AudioService")
                            .getDeclaredField("instance")
                            .apply { isAccessible = true }
                            .get(null) as? android.app.Service
                    } catch (_: Exception) {
                        null
                    }
                    service?.let {
                        ServiceCompat.stopForeground(it, ServiceCompat.STOP_FOREGROUND_REMOVE)
                    }
                    result.success(null)
                }
                "canInstallUpdates" -> result.success(canInstallUpdates())
                "installUpdate" -> installUpdate(
                    call.argument<String>("path").orEmpty(),
                    result
                )
                "stop" -> {
                    finishPreview()
                    result.success(null)
                }
                "keepScreenOn" -> {
                    // Singers read lyrics without touching the phone.
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        configureYoutube(MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "karaoke_anything/youtube"
        ))

        val processing = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "karaoke_anything/processing"
        )
        ProcessingService.onCancel = {
            runOnUiThread { processing.invokeMethod("cancel", null) }
        }
        processing.setMethodCallHandler { call, result ->
            val status = call.argument<String>("status").orEmpty()
            try {
                when (call.method) {
                    "start" -> {
                        askForNotifications()
                        ProcessingService.start(applicationContext, status)
                    }
                    "update" -> ProcessingService.update(status)
                    "stop" -> ProcessingService.stop(applicationContext)
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            } catch (error: Exception) {
                // Processing continues without the notification.
                result.error("service_failed", error.message, null)
            }
        }
        Extras.configure(this, flutterEngine)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // The engine may still be running from before this screen was closed;
        // then Dart asked for shared text long ago and must be sent it.
        val warm = FlutterEngineCache.getInstance().contains(AudioServicePlugin.getFlutterEngineId())
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) return
        val text = sharedTextOf(intent)
        // Dart asks for this once it has started.
        if (warm && text != null) audioChannel?.invokeMethod("sharedText", text) else sharedText = text
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val text = sharedTextOf(intent) ?: return
        audioChannel?.invokeMethod("sharedText", text) ?: run { sharedText = text }
    }

    /** Text shared from another app, such as a link from YouTube's Share button. */
    private fun sharedTextOf(intent: Intent?): String? =
        if (intent?.action == Intent.ACTION_SEND) intent.getStringExtra(Intent.EXTRA_TEXT) else null

    private fun configureYoutube(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            val url = call.argument<String>("url").orEmpty()
            when (call.method) {
                // Parsing the ID needs no network, so answer right away.
                "id" -> try {
                    result.success(YoutubeAudio.videoId(url))
                } catch (error: YoutubeException) {
                    result.error(error.code, null, null)
                }
                "info" -> youtube.execute {
                    try {
                        val info = YoutubeAudio.info(url)
                        runOnUiThread { result.success(info) }
                    } catch (error: Exception) {
                        val code = (error as? YoutubeException)?.code ?: "extraction"
                        runOnUiThread { result.error(code, error.cause?.message, null) }
                    }
                }
                "search", "searchMore" -> youtubeSearch.execute {
                    try {
                        val page = if (call.method == "search") {
                            YoutubeAudio.search(call.argument<String>("query").orEmpty())
                        } else {
                            YoutubeAudio.searchMore()
                        }
                        runOnUiThread { result.success(page) }
                    } catch (error: Exception) {
                        val code = (error as? YoutubeException)?.code ?: "extraction"
                        runOnUiThread { result.error(code, error.cause?.message, null) }
                    }
                }
                "download", "downloadVideo" -> {
                    val directory = File(call.argument<String>("directory").orEmpty())
                    val maxHeight = call.argument<Int>("maxHeight") ?: 480
                    val video = call.method == "downloadVideo"
                    youtubeCancelled.set(false)
                    youtube.execute {
                        try {
                            val progress = { fraction: Double ->
                                runOnUiThread { channel.invokeMethod("progress", fraction) }
                            }
                            val file = if (video) {
                                YoutubeAudio.downloadVideo(
                                    url, directory, maxHeight, progress, youtubeCancelled::get
                                )
                            } else {
                                YoutubeAudio.download(url, directory, progress, youtubeCancelled::get)
                            }
                            runOnUiThread { result.success(file.path) }
                        } catch (_: YoutubeCancelled) {
                            runOnUiThread { result.error("cancelled", null, null) }
                        } catch (error: Exception) {
                            val code = (error as? YoutubeException)?.code ?: "network"
                            runOnUiThread { result.error(code, error.cause?.message, null) }
                        }
                    }
                }
                "cancel" -> {
                    youtubeCancelled.set(true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** The progress notification needs this on Android 13+. Processing works
     * without it, so the answer is not awaited. */
    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT < 33) return
        val permission = Manifest.permission.POST_NOTIFICATIONS
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return
        if (pendingPermission != null) return
        requestPermissions(arrayOf(permission), NOTIFICATION_PERMISSION_REQUEST)
    }

    private fun scanWithPermission(result: MethodChannel.Result) {
        val permission = if (Build.VERSION.SDK_INT >= 33) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        when {
            checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED -> scan(result)
            pendingPermission != null -> result.error("scan_in_progress", null, null)
            else -> {
                pendingPermission = result
                requestPermissions(arrayOf(permission), AUDIO_PERMISSION_REQUEST)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != AUDIO_PERMISSION_REQUEST) return
        val result = pendingPermission ?: return
        pendingPermission = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            scan(result)
        } else {
            result.error("permission_denied", null, null)
        }
    }

    private fun scan(result: MethodChannel.Result) {
        io.execute {
            try {
                val tracks = readTracks()
                runOnUiThread { result.success(tracks) }
            } catch (error: Exception) {
                runOnUiThread {
                    val code = if (error is SecurityException) "permission_denied" else "scan_failed"
                    result.error(code, null, null)
                }
            }
        }
    }

    private fun readTracks(): List<Map<String, Any>> {
        val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val columns = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.DURATION
        )
        // Songs only: no ringtones, sound effects, short clips or voice
        // recordings (recorder apps save to Recordings/, e.g. Music/Recordings).
        val selection = buildList {
            add("${MediaStore.Audio.Media.DURATION} >= $MIN_SONG_MS")
            add("${MediaStore.Audio.Media.IS_RINGTONE} = 0")
            add("${MediaStore.Audio.Media.IS_ALARM} = 0")
            add("${MediaStore.Audio.Media.IS_NOTIFICATION} = 0")
            if (Build.VERSION.SDK_INT >= 29) {
                add("${MediaStore.MediaColumns.RELATIVE_PATH} NOT LIKE '%Recordings/%'")
            }
            if (Build.VERSION.SDK_INT >= 31) {
                add("${MediaStore.Audio.Media.IS_RECORDING} = 0")
            }
        }.joinToString(" AND ")
        val cursor = checkNotNull(contentResolver.query(
            collection,
            columns,
            selection,
            null,
            "${MediaStore.Audio.Media.TITLE} ASC"
        ))
        return cursor.use {
            val (id, title, name, artist, duration) = columns.map(cursor::getColumnIndexOrThrow)
            buildList {
                while (cursor.moveToNext()) {
                    add(mapOf(
                        "uri" to ContentUris.withAppendedId(collection, cursor.getLong(id)).toString(),
                        "title" to (cursor.getString(title)?.takeIf(String::isNotBlank)
                            ?: cursor.getString(name).orEmpty()),
                        "artist" to cursor.getString(artist).orEmpty(),
                        "duration" to cursor.getLong(duration)
                    ))
                }
            }
        }
    }

    /** SHA-256 of the file's bytes, so the same song maps to one cache entry. */
    /** The cover picture embedded in an audio file, or null. */
    private fun artwork(uri: Uri, result: MethodChannel.Result) {
        io.execute {
            val picture = embeddedPicture(uri)
            runOnUiThread { result.success(picture) }
        }
    }

    private fun embeddedPicture(uri: Uri): ByteArray? = try {
        MediaMetadataRetriever().run {
            try {
                setDataSource(this@MainActivity, uri)
                embeddedPicture
            } finally {
                release()
            }
        }
    } catch (_: Exception) {
        null
    }

    /**
     * Saves a song's cover as WebP at [path]: the first of [urls] that
     * downloads, cropped to 16:9 as YouTube thumbnails are shown, or else
     * the picture embedded in the audio at [uri]. Answers whether there was
     * one.
     */
    private fun saveCover(urls: List<String>, uri: String?, path: String, result: MethodChannel.Result) {
        covers.execute {
            val saved = try {
                val downloaded = urls.firstNotNullOfOrNull(::download)
                when {
                    downloaded != null -> writeWebp(downloaded, File(path), wide = true)
                    uri != null -> embeddedPicture(Uri.parse(uri))
                        ?.let { writeWebp(it, File(path), wide = false) } ?: false
                    else -> false
                }
            } catch (_: Exception) {
                false
            }
            runOnUiThread { result.success(saved) }
        }
    }

    private fun download(url: String): ByteArray? = try {
        (URL(url).openConnection() as HttpURLConnection).run {
            connectTimeout = 15_000
            readTimeout = 15_000
            try {
                if (responseCode == 200) inputStream.use { it.readBytes() } else null
            } finally {
                disconnect()
            }
        }
    } catch (_: Exception) {
        null
    }

    /**
     * Scales [bytes] down to [COVER_WIDTH] wide and writes it as lossy WebP.
     * [wide] crops taller pictures to 16:9, which drops the black bars of
     * YouTube's 4:3 thumbnails.
     */
    private fun writeWebp(bytes: ByteArray, target: File, wide: Boolean): Boolean {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0) return false
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= COVER_WIDTH) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(
            bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }
        ) ?: return false
        val cropped = if (wide && decoded.height * 16 > decoded.width * 9) {
            val height = decoded.width * 9 / 16
            Bitmap.createBitmap(decoded, 0, (decoded.height - height) / 2, decoded.width, height)
        } else {
            decoded
        }
        val width = minOf(COVER_WIDTH, cropped.width)
        val height = maxOf(1, cropped.height * width / cropped.width)
        val scaled = Bitmap.createScaledBitmap(cropped, width, height, true)
        val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Bitmap.CompressFormat.WEBP_LOSSY
        } else {
            @Suppress("DEPRECATION")
            Bitmap.CompressFormat.WEBP
        }
        // Written beside the target and renamed, so a reader never sees half.
        val partial = File(target.path + ".part")
        partial.outputStream().use { scaled.compress(format, 75, it) }
        if (scaled !== cropped) scaled.recycle()
        if (cropped !== decoded) cropped.recycle()
        decoded.recycle()
        return partial.renameTo(target)
    }

    private fun hash(uri: Uri, result: MethodChannel.Result) {
        io.execute {
            try {
                val digest = MessageDigest.getInstance("SHA-256")
                checkNotNull(contentResolver.openInputStream(uri)).use { input ->
                    val buffer = ByteArray(1 shl 16)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        digest.update(buffer, 0, read)
                    }
                }
                val hex = digest.digest().joinToString("") { "%02x".format(it) }
                runOnUiThread { result.success(hex) }
            } catch (_: Exception) {
                runOnUiThread { result.error("read_failed", null, null) }
            }
        }
    }

    private fun preview(uri: Uri, result: MethodChannel.Result) {
        finishPreview()
        previewResult = result
        try {
            val preview = MediaPlayer()
            player = preview
            preview.setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build())
            preview.setOnPreparedListener {
                if (player === it) {
                    try {
                        it.start()
                    } catch (_: IllegalStateException) {
                        finishPreview("playback_failed")
                    }
                }
            }
            preview.setOnCompletionListener { if (player === it) finishPreview() }
            preview.setOnErrorListener { source, _, _ ->
                if (player === source) finishPreview("playback_failed")
                true
            }
            preview.setDataSource(this, uri)
            preview.prepareAsync()
        } catch (_: Exception) {
            finishPreview("playback_failed")
        }
    }

    /** Whether the user lets Karany install apps (asked once, in Settings). */
    private fun canInstallUpdates(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()

    /**
     * Opens the system installer on a downloaded update, which shows what it
     * installs and asks the user. Android only accepts it over this app if it
     * is signed with the same key. Without permission to install apps yet,
     * opens the Settings screen to allow it and returns "permission".
     */
    private fun installUpdate(path: String, result: MethodChannel.Result) {
        val file = File(path)
        val updates = File(cacheDir, "updates")
        if (!file.isFile || file.parentFile?.canonicalPath != updates.canonicalPath) {
            return result.error("invalid_update", null, null)
        }
        if (!canInstallUpdates()) {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                )
            )
            return result.success("permission")
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
        startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        })
        result.success("started")
    }

    private fun finishPreview(error: String? = null) {
        val previousPlayer = player
        player = null
        previousPlayer?.release()
        val result = previewResult
        previewResult = null
        if (error == null) result?.success(null) else result?.error(error, null, null)
    }

    override fun onStop() {
        finishPreview()
        super.onStop()
    }

    override fun onDestroy() {
        // Dart keeps running in the shared engine, so processing and its
        // notification go on; only what belongs to this screen stops.
        finishPreview()
        pendingPermission?.error("scan_failed", null, null)
        pendingPermission = null
        audioChannel = null
        super.onDestroy()
    }

    private companion object {
        const val AUDIO_PERMISSION_REQUEST = 1
        const val NOTIFICATION_PERMISSION_REQUEST = 2

        /** Shorter audio is a sound effect or a clip, not a song to sing. */
        const val MIN_SONG_MS = 30_000

        /** Stored covers are this wide: sharp as the karaoke screen's cover. */
        const val COVER_WIDTH = 640
    }
}

/** Background workers shared by every instance of [MainActivity]. */
private object Workers {
    val io = Executors.newSingleThreadExecutor()
    val youtube = Executors.newSingleThreadExecutor()
    // Searching must not wait behind a download.
    val youtubeSearch = Executors.newSingleThreadExecutor()
    val covers = Executors.newSingleThreadExecutor()
    val youtubeCancelled = AtomicBoolean(false)
}
