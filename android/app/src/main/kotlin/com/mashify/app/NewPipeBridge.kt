package com.mashify.app

import okhttp3.OkHttpClient
import okhttp3.RequestBody.Companion.toRequestBody
import org.schabi.newpipe.extractor.InfoItem
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.Page
import org.schabi.newpipe.extractor.linkhandler.SearchQueryHandler
import org.schabi.newpipe.extractor.search.SearchInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem
import org.schabi.newpipe.extractor.stream.StreamType
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import java.util.concurrent.TimeUnit

private const val BROWSER_UA =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) Gecko/20100101 Firefox/128.0"

/** NewPipe Extractor diye YouTube theke audio stream ber kore. */
object NewPipeBridge {
    @Volatile
    private var ready = false

    private fun ensureInit() {
        if (ready) return
        synchronized(this) {
            if (!ready) {
                NewPipe.init(OkDownloader)
                ready = true
            }
        }
    }

    private val pages = java.util.concurrent.ConcurrentHashMap<String, Pair<SearchQueryHandler, Page>>()

    /** YouTube HTML scrape na kore InnerTube API diye search — Google abuse block e atke na. */
    fun search(query: String): Map<String, Any?> {
        ensureInit()
        val svc = ServiceList.YouTube
        val handler = svc.searchQHFactory.fromQuery(query, listOf("videos"), "")
        val info = SearchInfo.getInfo(svc, handler)
        return pack(handler, info.relatedItems, info.nextPage)
    }

    fun searchMore(token: String): Map<String, Any?> {
        ensureInit()
        val saved = pages.remove(token) ?: return mapOf("items" to emptyList<Any>(), "next" to null)
        val p = SearchInfo.getMoreItems(ServiceList.YouTube, saved.first, saved.second)
        return pack(saved.first, p.items, p.nextPage)
    }

    private fun pack(handler: SearchQueryHandler, items: List<InfoItem>, next: Page?): Map<String, Any?> {
        val out = items.filterIsInstance<StreamInfoItem>()
            .filter { it.duration > 0 && it.streamType != StreamType.LIVE_STREAM }
            .map {
                mapOf(
                    "id" to it.url.substringAfter("v=").substringBefore("&"),
                    "title" to it.name,
                    "author" to (it.uploaderName ?: ""),
                    "d" to it.duration * 1000,
                )
            }
        var token: String? = null
        if (next != null) {
            if (pages.size > 60) pages.clear()
            token = java.util.UUID.randomUUID().toString()
            pages[token] = Pair(handler, next)
        }
        return mapOf("items" to out, "next" to token)
    }

    fun audioStreams(id: String): List<Map<String, Any?>> {
        ensureInit()
        // StreamInfo.getInfo na — related video/metadata parse korte hoy na, tai druto
        val ex = ServiceList.YouTube.getStreamExtractor("https://www.youtube.com/watch?v=$id")
        ex.fetchPage()
        return ex.audioStreams
            .filter { it.isUrl && it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP }
            .sortedByDescending { it.averageBitrate }
            .map { s ->
                val url = s.content
                mapOf(
                    "url" to url,
                    "mime" to (s.format?.mimeType ?: "audio/webm"),
                    "bitrate" to s.averageBitrate * 1000,
                    "headers" to headersFor(url),
                )
            }
    }

    /** Stream URL je client er, tar User-Agent dite hoy, na hole YouTube 403 dey. */
    private fun headersFor(url: String): Map<String, String> {
        val ua = clientUserAgent(url)
        if (ua != null) return mapOf("User-Agent" to ua)
        return mapOf(
            "User-Agent" to BROWSER_UA,
            "Referer" to "https://www.youtube.com/",
            "Origin" to "https://www.youtube.com",
        )
    }

    /** NewPipe er helper reflection diye — version bodlaleo compile bhangbe na. */
    private fun clientUserAgent(url: String): String? = try {
        val h = Class.forName("org.schabi.newpipe.extractor.services.youtube.YoutubeParsingHelper")
        fun isType(name: String): Boolean = try {
            h.getMethod(name, String::class.java).invoke(null, url) == true
        } catch (e: Throwable) {
            false
        }
        fun ua(name: String): String? = try {
            h.getMethod(name, Localization::class.java).invoke(null, *arrayOf<Any?>(null)) as? String
        } catch (e: Throwable) {
            null
        }
        when {
            isType("isAndroidStreamingUrl") -> ua("getAndroidUserAgent")
            isType("isIosStreamingUrl") -> ua("getIosUserAgent")
            else -> null
        }
    } catch (e: Throwable) {
        null
    }
}

/** NewPipe er network request OkHttp diye. */
object OkDownloader : Downloader() {
    private val client = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build()

    override fun execute(request: Request): Response {
        val data = request.dataToSend()
        val body = data?.toRequestBody()
            ?: if (request.httpMethod() == "POST") ByteArray(0).toRequestBody() else null

        val builder = okhttp3.Request.Builder()
            .method(request.httpMethod(), body)
            .url(request.url())
            .header("User-Agent", BROWSER_UA)

        request.headers().forEach { (name, values) ->
            builder.removeHeader(name)
            values.forEach { builder.addHeader(name, it) }
        }

        client.newCall(builder.build()).execute().use { r ->
            if (r.code == 429) {
                throw ReCaptchaException("reCaptcha Challenge requested", request.url())
            }
            val text = r.body?.string()
            return Response(r.code, r.message, r.headers.toMultimap(), text, r.request.url.toString())
        }
    }
}
