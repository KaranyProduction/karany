package com.example.karaoke_anything

import android.text.Html
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import org.schabi.newpipe.extractor.Image
import org.schabi.newpipe.extractor.MediaFormat
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.Page
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.AgeRestrictedContentException
import org.schabi.newpipe.extractor.exceptions.ContentNotAvailableException
import org.schabi.newpipe.extractor.exceptions.GeographicRestrictionException
import org.schabi.newpipe.extractor.exceptions.PaidContentException
import org.schabi.newpipe.extractor.exceptions.ParsingException
import org.schabi.newpipe.extractor.exceptions.PrivateContentException
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.exceptions.SignInConfirmNotBotException
import org.schabi.newpipe.extractor.localization.ContentCountry
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.search.SearchExtractor
import org.schabi.newpipe.extractor.services.youtube.YoutubeParsingHelper
import org.schabi.newpipe.extractor.services.youtube.linkHandler.YoutubeSearchQueryHandlerFactory
import org.schabi.newpipe.extractor.services.youtube.linkHandler.YoutubeStreamLinkHandlerFactory
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.AudioTrackType
import org.schabi.newpipe.extractor.stream.Description
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem
import org.schabi.newpipe.extractor.stream.StreamType
import org.schabi.newpipe.extractor.stream.VideoStream

/** A failure Dart shows to the user; [code] picks the message. */
class YoutubeException(val code: String, cause: Throwable? = null) : Exception(code, cause)

class YoutubeCancelled : Exception()

/**
 * Reads YouTube video details and downloads the audio track with
 * NewPipeExtractor. All calls block; run them off the main thread.
 */
object YoutubeAudio {
    private const val USER_AGENT =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:153.0) Gecko/20100101 Firefox/153.0"

    // YouTube throttles large single requests, so fetch the stream in parts,
    // the way NewPipe's player does.
    private const val CHUNK = 4L * 1024 * 1024
    private const val RETRIES = 3

    @Volatile
    private var initialized = false

    internal fun init() {
        if (initialized) return
        synchronized(this) {
            if (!initialized) {
                NewPipe.init(HttpDownloader, Localization("vi", "VN"), ContentCountry("VN"))
                initialized = true
            }
        }
    }

    /** The video ID, without network access. */
    fun videoId(url: String): String = try {
        YoutubeStreamLinkHandlerFactory.getInstance().getId(url)
    } catch (error: ParsingException) {
        throw YoutubeException("invalid_link", error)
    }

    fun info(url: String): Map<String, Any> {
        val info = load(url)
        return mapOf(
            "id" to info.id,
            "title" to info.name,
            "uploader" to info.uploaderName.orEmpty(),
            "duration" to info.duration,
            // Many Vietnamese uploads put the lyrics here.
            "description" to plainText(info.description)
        )
    }

    // Search results that can be songs: not shorts, previews or hour-long mixes.
    private const val MIN_SECONDS = 30L
    private const val MAX_SECONDS = 20L * 60

    // The last search, which searchMore() continues.
    private var searchExtractor: SearchExtractor? = null
    private var nextPage: Page? = null

    /** Videos for [query]: the first page of results. */
    @Synchronized
    fun search(query: String): Map<String, Any> {
        init()
        try {
            val extractor = ServiceList.YouTube.getSearchExtractor(
                query, listOf(YoutubeSearchQueryHandlerFactory.VIDEOS), ""
            )
            extractor.fetchPage()
            val page = extractor.initialPage
            searchExtractor = extractor
            nextPage = if (page.hasNextPage()) page.nextPage else null
            return results(page.items)
        } catch (error: Exception) {
            throw YoutubeException(errorCode(error), error)
        }
    }

    /** The next page of the last search; no items once it has run out. */
    @Synchronized
    fun searchMore(): Map<String, Any> {
        val extractor = searchExtractor
        val page = nextPage ?: return mapOf("items" to emptyList<Any>(), "more" to false)
        try {
            val items = extractor!!.getPage(page)
            nextPage = if (items.hasNextPage()) items.nextPage else null
            return results(items.items)
        } catch (error: Exception) {
            throw YoutubeException(errorCode(error), error)
        }
    }

    private fun results(items: List<Any>): Map<String, Any> = mapOf(
        "items" to items.filterIsInstance<StreamInfoItem>().filter {
            it.streamType == StreamType.VIDEO_STREAM &&
                !it.isShortFormContent &&
                it.duration in MIN_SECONDS..MAX_SECONDS
        }.mapNotNull { item ->
            val id = try {
                videoId(item.url)
            } catch (_: YoutubeException) {
                return@mapNotNull null
            }
            mapOf(
                "id" to id,
                "url" to item.url,
                "title" to item.name,
                "uploader" to item.uploaderName.orEmpty(),
                "duration" to item.duration,
                "views" to item.viewCount,
                "thumbnail" to thumbnail(item.thumbnails).orEmpty()
            )
        },
        "more" to (nextPage != null)
    )

    /** The smallest thumbnail that still looks sharp in a list row. */
    internal fun thumbnail(images: List<Image>): String? {
        val sorted = images.sortedBy { it.width }
        return (sorted.firstOrNull { it.width >= 320 } ?: sorted.lastOrNull())?.url
    }

    internal fun plainText(description: Description?): String {
        val content = description?.content.orEmpty()
        return if (description?.type == Description.Type.HTML) {
            Html.fromHtml(content, Html.FROM_HTML_MODE_LEGACY).toString()
        } else {
            content
        }
    }

    /**
     * Downloads the best original-language audio stream into [directory].
     * Returns the file. [progress] gets the finished fraction; [cancelled] is
     * polled between reads.
     */
    fun download(
        url: String,
        directory: File,
        progress: (Double) -> Unit,
        cancelled: () -> Boolean
    ): File {
        val stream = bestAudio(load(url))
        val target = File(directory, "youtube.${stream.format?.suffix ?: "audio"}")
        return save(stream.content, stream.itagItem?.contentLength, target, progress, cancelled)
    }

    /**
     * Downloads the video track alone (YouTube keeps sound in a separate
     * stream above 360p) at the largest height up to [maxHeight], H.264 in
     * MP4 when there is one, which every phone decodes in hardware.
     */
    fun downloadVideo(
        url: String,
        directory: File,
        maxHeight: Int,
        progress: (Double) -> Unit,
        cancelled: () -> Boolean
    ): File {
        val stream = bestVideo(load(url), maxHeight)
        val target = File(directory, "video.${stream.format?.suffix ?: "mp4"}")
        return save(stream.content, stream.itagItem?.contentLength, target, progress, cancelled)
    }

    internal fun bestVideo(info: StreamInfo, maxHeight: Int): VideoStream {
        val candidates = info.videoOnlyStreams.filter {
            it.isUrl && it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.height > 0
        }
        fun rank(it: VideoStream) = Triple(
            it.height <= maxHeight,
            // Taller within the limit, else the smallest above it.
            if (it.height <= maxHeight) it.height else -it.height,
            it.format == MediaFormat.MPEG_4
        )
        return candidates.maxWithOrNull(
            compareBy<VideoStream>({ rank(it).first }, { rank(it).second }, { rank(it).third }, { -it.fps })
        ) ?: throw YoutubeException("no_video")
    }

    /** Downloads [content] into [target] in parts; [length] when known. */
    private fun save(
        content: String,
        length: Long?,
        target: File,
        progress: (Double) -> Unit,
        cancelled: () -> Boolean
    ): File {
        val total = length?.takeIf { it > 0 }
        RandomAccessFile(target, "rw").use { out ->
            out.setLength(0)
            var position = 0L
            var request = 0
            while (total == null || position < total) {
                if (cancelled()) throw YoutubeCancelled()
                val end = position + CHUNK - 1
                val read = fetchChunk(content, position, end, request++, out, cancelled)
                position += read
                if (total != null) progress(position.toDouble() / total)
                // Without a known length, a short part means the stream ended.
                if (read < CHUNK && total == null) break
                if (read == 0L) throw YoutubeException("network")
            }
        }
        if (target.length() == 0L) throw YoutubeException("no_audio")
        return target
    }

    internal fun load(url: String): StreamInfo {
        init()
        val info = try {
            StreamInfo.getInfo(ServiceList.YouTube, url)
        } catch (error: Exception) {
            throw YoutubeException(errorCode(error), error)
        }
        if (info.streamType == StreamType.LIVE_STREAM ||
            info.streamType == StreamType.AUDIO_LIVE_STREAM
        ) {
            throw YoutubeException("live")
        }
        return info
    }

    internal fun errorCode(error: Exception): String = when (error) {
        is AgeRestrictedContentException -> "age_restricted"
        is PrivateContentException -> "private"
        is GeographicRestrictionException -> "geo"
        is PaidContentException -> "paid"
        is SignInConfirmNotBotException, is ReCaptchaException -> "bot_check"
        is ContentNotAvailableException -> "unavailable"
        is IOException -> "network"
        else -> "extraction"
    }

    internal fun bestAudio(info: StreamInfo): AudioStream {
        val candidates = info.audioStreams.filter {
            it.isUrl && it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP
        }
        // Dubbed and described tracks would give the wrong vocals.
        val original = candidates.filter {
            it.audioTrackType == null || it.audioTrackType == AudioTrackType.ORIGINAL
        }.ifEmpty { candidates }
        return original.maxByOrNull { maxOf(it.averageBitrate, it.bitrate) }
            ?: throw YoutubeException("no_audio")
    }

    /** Appends bytes [start]..[end] of the stream to [out]. Returns the count. */
    private fun fetchChunk(
        content: String,
        start: Long,
        end: Long,
        request: Int,
        out: RandomAccessFile,
        cancelled: () -> Boolean
    ): Long {
        var attempt = 0
        while (true) {
            val mark = out.filePointer
            try {
                return readRange(content, start, end, request, out, cancelled)
            } catch (error: IOException) {
                out.seek(mark)
                out.setLength(mark)
                if (++attempt >= RETRIES) throw YoutubeException("network", error)
            }
        }
    }

    private fun readRange(
        content: String,
        start: Long,
        end: Long,
        request: Int,
        out: RandomAccessFile,
        cancelled: () -> Boolean
    ): Long {
        val url = "$content&range=$start-$end&rn=$request"
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 30_000
            connection.readTimeout = 30_000
            val agent = if (YoutubeParsingHelper.isVisionOsStreamingUrl(url)) {
                YoutubeParsingHelper.getVisionOsUserAgent(null)
            } else {
                USER_AGENT
            }
            connection.setRequestProperty("User-Agent", agent)
            connection.setRequestProperty("Accept-Encoding", "identity")
            // YouTube's own clients POST this body to videoplayback URLs.
            connection.requestMethod = "POST"
            connection.doOutput = true
            val body = byteArrayOf(0x78, 0)
            connection.setFixedLengthStreamingMode(body.size)
            connection.outputStream.use { it.write(body) }
            val code = connection.responseCode
            if (code == 403) throw YoutubeException("forbidden")
            if (code == 416) return 0
            if (code !in 200..299) throw IOException("HTTP $code")
            var count = 0L
            val buffer = ByteArray(64 * 1024)
            connection.inputStream.use { input ->
                while (true) {
                    if (cancelled()) throw YoutubeCancelled()
                    val read = input.read(buffer)
                    if (read < 0) break
                    out.write(buffer, 0, read)
                    count += read
                }
            }
            return count
        } finally {
            connection.disconnect()
        }
    }

    /** Sends NewPipeExtractor's requests with HttpURLConnection. */
    private object HttpDownloader : Downloader() {
        override fun execute(request: Request): Response {
            val connection = URL(request.url()).openConnection() as HttpURLConnection
            try {
                connection.connectTimeout = 30_000
                connection.readTimeout = 30_000
                connection.requestMethod = request.httpMethod()
                connection.setRequestProperty("User-Agent", USER_AGENT)
                for ((name, values) in request.headers()) {
                    values.forEachIndexed { index, value ->
                        if (index == 0) {
                            connection.setRequestProperty(name, value)
                        } else {
                            connection.addRequestProperty(name, value)
                        }
                    }
                }
                val body = request.dataToSend()
                if (body != null) {
                    connection.doOutput = true
                    connection.setFixedLengthStreamingMode(body.size)
                    connection.outputStream.use { it.write(body) }
                }
                val code = connection.responseCode
                if (code == 429) throw ReCaptchaException("reCaptcha Challenge requested", request.url())
                val stream = if (code >= 400) connection.errorStream else connection.inputStream
                val text = stream?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
                val headers = connection.headerFields.filterKeys { it != null }
                return Response(code, connection.responseMessage, headers, text, connection.url.toString())
            } finally {
                connection.disconnect()
            }
        }
    }
}
